(* Compiles main.sml in the current folder without running it, and saves the
   result in .build/program for bin/run-program.sh to load. *)

local
  val loaded = ref ["main.sml"]
in
  (* Loads a file the first time it is named, so a file can load the files it needs. *)
  fun use file =
    if List.exists (fn name => name = file) (!loaded) then ()
    else (loaded := file :: !loaded; PolyML.use file)
end;

local
  fun insert (name, []) = [name]
    | insert (name, first :: rest) =
        if name < first then name :: first :: rest else first :: insert (name, rest)

  fun sources () =
    let
      val folder = OS.FileSys.openDir "."
      fun names found =
        case OS.FileSys.readDir folder of
          NONE => found
        | SOME name => names (if String.isSuffix ".sml" name then insert (name, found) else found)
    in
      names [] before OS.FileSys.closeDir folder
    end
in
  val () = List.app use (sources ())
end;

val runProgram : (unit -> unit) ref = ref (fn () => ());

local
  open PolyML.Compiler

  fun toStdErr text = TextIO.output (TextIO.stdErr, text)

  fun send fields = WorldsEvents.send (map WorldsEvents.escape fields)

  (* A message from the compiler, as one piece of text. *)
  fun show (message, width) =
    let
      val out = ref []
    in
      PolyML.prettyPrint (fn s => out := s :: !out, width) message;
      String.concat (rev (!out))
    end

  (* What the compiler found in main.sml, newest first: each error's
     location, with columns counted from 0, its message on one line and its
     text as printed. *)
  val found : (PolyML.location * string * string) list ref = ref []

  (* The compiler gives a tree when it could parse the file, so an error
     without a tree is a syntax error. *)
  val parsed = ref false

  (* Prints each error and warning as the compiler would, and keeps each error. *)
  fun noteError {message, hard, location : PolyML.location, context} =
    let
      val full =
        case context of
          NONE => message
        | SOME near =>
            PolyML.PrettyBlock (0, true, [],
              [ message, PolyML.PrettyBreak (1, 0),
                PolyML.PrettyBlock (2, false, [], [PolyML.PrettyString "Found near", PolyML.PrettyBreak (1, 0), near]) ])
      val raw =
        "main.sml:" ^ Int.toString (#startLine location) ^ (if hard then ": error: " else ": warning: ")
        ^ show (full, !lineLength)
      val oneLine = String.concatWith " " (String.tokens Char.isSpace (show (message, 1000000)))
    in
      toStdErr raw;
      if hard then found := (location, oneLine, raw) :: !found else ()
    end

  (* Puts what a compile declared into the global name space, as the compiler
     does by default. *)
  fun enter {fixes, values, structures, signatures, functors, types} =
    let
      val space = PolyML.globalNameSpace
    in
      List.app (#enterFix space) fixes;
      List.app (#enterVal space) values;
      List.app (#enterStruct space) structures;
      List.app (#enterSig space) signatures;
      List.app (#enterFunct space) functors;
      List.app (#enterType space) types
    end

  (* The lines around main.sml turn it into the body of a functor, which is
     compiled now and run when the functor is applied. *)
  fun compile (text, firstLine) =
    let
      val position = ref 0
      val line = ref firstLine
      val column = ref 0
      fun next () =
        if !position >= size text then NONE
        else
          let
            val character = String.sub (text, !position)
          in
            position := !position + 1;
            if character = #"\n" then (line := !line + 1; column := 0) else column := !column + 1;
            SOME character
          end
      fun result (tree, code) =
        ( parsed := isSome tree
        ; case code of
            SOME code => (fn () => enter (code ()))
          | NONE => raise Fail "Static Errors" )
    in
      PolyML.compiler (next,
        [ CPFileName "main.sml", CPLineNo (fn () => !line), CPLineOffset (fn () => !column),
          CPOutStream toStdErr, CPErrorMessageProc noteError, CPCompilerResultFun result ])
    end

  (* Sends what stopped the build. Only the first syntax error is sent,
     because the ones after it often come from the first. A line past the end
     of main.sml is the "end" that closes the functor, so the error goes on
     the last line, with no columns. *)
  (* "] expected but end was found" names the end of the functor. *)
  fun atEnd message =
    let
      val wrapper = " but end was found"
    in
      if String.isSuffix wrapper message
      then String.substring (message, 0, size message - size wrapper) ^ " but the file ended"
      else message
    end

  fun sendBuildErrors (lastLine, failure) =
    let
      val kind = if !parsed then "compile" else "syntax"
      val errors = rev (!found)
      val errors = if !parsed then errors else List.take (errors, Int.min (1, length errors))
      fun inMain line = Int.toString (Int.max (1, Int.min (line, lastLine)))
      fun sendOne ({startLine, startPosition, endLine, endPosition, ...} : PolyML.location, message, raw) =
        if startLine > lastLine then
          send
            [ "@error_raised", kind, inMain startLine, "",
              atEnd message, "raw", raw ]
        else
          send
            [ "@error_raised", kind, inMain startLine, "", message,
              "start_column", Int.toString (startPosition + 1),
              "end_line", inMain endLine,
              "end_column", Int.toString (Int.max (endPosition, startPosition + 1)),
              "raw", raw ]
    in
      if null errors then send ["@error_raised", "syntax", inMain lastLine, "", exnMessage failure]
      else List.app sendOne errors
    end

  (* An exception has no record of the line that raised it, unless the code
     named it in a raise. So each function in main.sml that an exception leaves
     notes the line it had reached, and the first note for an exception is the
     line that raised it, with the stack at that moment. *)
  val raised : (exn * int * int * (int * string) list) option ref = ref NONE

  (* Poly/ML names a function of main.sml by its place in the functor, such as
     "Program().walk", and the top level of the file as "?". *)
  fun functionName name =
    if name = "?" then ""
    else if String.isPrefix "Program()." name then String.extract (name, size "Program().", NONE)
    else name

  fun frame state =
    ( #startLine (PolyML.DebuggerInterface.debugLocation state)
    , functionName (PolyML.DebuggerInterface.debugFunction state) )

  fun note failure =
    let
      open PolyML.DebuggerInterface
      val stack = debugState (Thread.Thread.self ())
      val depth = length stack
      val same =
        case !raised of
          SOME (earlier, _, above, _) => PolyML.pointerEq (earlier, failure) andalso depth < above
        | NONE => false
    in
      case (same, !raised, stack) of
        (true, SOME (_, line, _, frames), _) => raised := SOME (failure, line, depth, frames)
      | (_, _, top :: _) => raised := SOME (failure, #startLine (debugLocation top), depth, map frame stack)
      | _ => ()
    end

  (* The top level of main.sml is not a function, so an exception raised
     there leaves no note. Its entry stays in the debugger's stack after the
     exception has left it, with the line it had reached. *)
  fun topLevel () =
    case PolyML.DebuggerInterface.debugState (Thread.Thread.self ()) of
      [] => (NONE, [])
    | stack as top :: _ =>
        (SOME (#startLine (PolyML.DebuggerInterface.debugLocation top)), map frame stack)

  fun report failure =
    let
      val (place, frames) =
        case (!raised, PolyML.Exception.exceptionLocation failure) of
          (SOME (noted, line, _, frames), _) =>
            if PolyML.pointerEq (noted, failure) then (SOME line, frames) else topLevel ()
        | (NONE, SOME {file = "main.sml", startLine, ...}) => (SOME startLine, [])
        | _ => topLevel ()
      val message = case failure of Fail text => text | _ => exnMessage failure
    in
      TextIO.flushOut TextIO.stdOut;
      send ["@error_raised", "runtime", case place of SOME line => Int.toString line | NONE => "", exnName failure, message];
      List.app (fn (line, function) => send ["@error_frame_added", Int.toString line, "main.sml", function]) frames;
      toStdErr ((case place of SOME line => "main.sml:" ^ Int.toString line ^ ": " | NONE => "")
        ^ "Exception- " ^ exnMessage failure ^ " raised\n");
      OS.Process.exit OS.Process.failure
    end

  fun run apply () =
    ( PolyML.DebuggerInterface.setOnExitException (SOME (fn _ => note))
    ; WorldsLines.start ()
    ; WorldsStdout.start ()
    ; apply () handle failure => report failure )

  val source = TextIO.inputAll (TextIO.openIn "main.sml")
  val lastLine = length (String.fields (fn c => c = #"\n") source) - (if String.isSuffix "\n" source then 1 else 0)

  (* Debugging keeps a record of the line each function has reached. *)
  val () = debug := true
  val define =
    compile ("functor Program () = struct\n" ^ source ^ "\nend;", 0)
    handle failure => (sendBuildErrors (lastLine, failure); OS.Process.exit OS.Process.failure)
  val () = debug := false
  val () = define ()
  val apply = compile ("structure Running = Program ();", 0)
in
  val () = runProgram := run apply
end;

val () = OS.FileSys.mkDir ".build" handle OS.SysErr _ => ();
val () = PolyML.SaveState.saveState ".build/program";
