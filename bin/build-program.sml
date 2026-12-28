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

  (* The lines around main.sml turn it into the body of a functor, which is
     compiled now and run when the functor is applied. *)
  fun compile (text, firstLine) =
    let
      val position = ref 0
      val line = ref firstLine
      fun next () =
        if !position >= size text then NONE
        else
          let
            val character = String.sub (text, !position)
          in
            position := !position + 1;
            if character = #"\n" then line := !line + 1 else ();
            SOME character
          end
    in
      PolyML.compiler (next, [CPFileName "main.sml", CPLineNo (fn () => !line), CPOutStream toStdErr])
    end

  (* An exception has no record of the line that raised it, unless the code
     named it in a raise. So each function in main.sml that an exception leaves
     notes the line it had reached, and the first note for an exception is the
     line that raised it. *)
  val raised : (exn * int * int) option ref = ref NONE

  fun note failure =
    let
      open PolyML.DebuggerInterface
      val stack = debugState (Thread.Thread.self ())
      val depth = length stack
      val same =
        case !raised of
          SOME (earlier, _, above) => PolyML.pointerEq (earlier, failure) andalso depth < above
        | NONE => false
    in
      case (same, !raised, stack) of
        (true, SOME (_, line, _), _) => raised := SOME (failure, line, depth)
      | (_, _, top :: _) => raised := SOME (failure, #startLine (debugLocation top), depth)
      | _ => ()
    end

  fun report failure =
    let
      val place =
        case (!raised, PolyML.Exception.exceptionLocation failure) of
          (SOME (noted, line, _), location) =>
            if PolyML.pointerEq (noted, failure) then SOME line
            else Option.mapPartial (fn {file, startLine, ...} => if file = "main.sml" then SOME startLine else NONE) location
        | (NONE, SOME {file = "main.sml", startLine, ...}) => SOME startLine
        | _ => NONE
      val place = case place of SOME line => "main.sml:" ^ Int.toString line ^ ": " | NONE => ""
    in
      TextIO.flushOut TextIO.stdOut;
      toStdErr (place ^ "Exception- " ^ exnMessage failure ^ " raised\n");
      OS.Process.exit OS.Process.failure
    end

  fun run apply () =
    ( PolyML.DebuggerInterface.setOnExitException (SOME (fn _ => note))
    ; WorldsStdout.start ()
    ; apply () handle failure => report failure )

  val source = TextIO.inputAll (TextIO.openIn "main.sml")

  (* Debugging keeps a record of the line each function has reached. *)
  val () = debug := true
  val define = compile ("functor Program () = struct\n" ^ source ^ "\nend;", 0)
  val () = debug := false
  val () = define ()
  val apply = compile ("structure Running = Program ();", 0)
in
  val () = runProgram := run apply
end;

val () = OS.FileSys.mkDir ".build" handle OS.SysErr _ => ();
val () = PolyML.SaveState.saveState ".build/program";
