(* Sends @line_started for each line of main.sml as it runs, and
   @variable_changed for each value that a line binds or changes.

   The build compiles main.sml with Poly/ML's debugging on, which puts a call
   to the debugger's breakpoint function before each declaration and each
   expression of a sequence. This file is compiled with debugging off, so its
   own code and the libraries' code send nothing. *)
structure WorldsLines :> sig
  val start : unit -> unit
end = struct
  open PolyML.DebuggerInterface

  val limit = 10000

  (* What a frame's values looked like at the last line it ran: the name, how
     many bindings of that name the frame could see, the value as text, and
     whether the value can change in place (a ref or an array). *)
  type binding = {name : string, count : int, text : string, mutable : bool}

  (* One entry for each function of main.sml that is running, innermost first:
     the line it last started and its values then. *)
  val frames : (int * binding list) list ref = ref []

  (* The frame depth and line of the last @line_started, so that a line with
     several statements on it sends one @line_started until it changes a value. *)
  val last : (int * int) option ref = ref NONE

  val sent = ref 0

  fun pretty value =
    let
      val out = ref []
      val () = PolyML.prettyPrint (fn s => out := s :: !out, 1000) value
      val text = String.concat (rev (!out))
    in
      if String.isSuffix "\n" text then String.substring (text, 0, size text - 1) else text
    end

  fun show value = pretty (PolyML.NameSpace.Values.print (value, 20))

  fun canChange value =
    let
      val words = String.tokens (not o Char.isAlphaNum)
        (pretty (PolyML.NameSpace.Values.printType (PolyML.NameSpace.Values.typeof value, 20, NONE)))
    in
      List.exists (fn word => word = "ref" orelse word = "array" orelse word = "Array") words
    end

  fun stack () = debugState (Thread.Thread.self ())

  (* The values a frame can see, with the innermost binding of each name.
     A value that was already shown is formatted again only if it can change
     or if a new binding now hides it, because formatting costs far more than
     the rest of the tracer. *)
  fun bindings (state, snapshot) =
    let
      val all = #allVal (debugLocalNameSpace state) ()
      fun count name = length (List.filter (fn (other, _) => other = name) all)
      fun read ([], seen) = rev seen
        | read ((name, value) :: rest, seen) =
            if List.exists (fn {name = other, ...} => other = name) seen
              orelse PolyML.NameSpace.Values.isConstructor value
            then read (rest, seen)
            else
              let
                val n = count name
                val binding =
                  case List.find (fn {name = other, ...} => other = name) snapshot of
                    SOME (old as {count, mutable = false, ...}) => if count = n then old else
                      let val mutable = canChange value in {name = name, count = n, text = show value, mutable = mutable} end
                  | _ => {name = name, count = n, text = show value, mutable = canChange value}
              in
                read (rest, binding :: seen)
              end
    in
      read (all, [])
    end

  (* Sends what changed since the snapshot, naming the line that changed it.
     A function's own name and other functions are left out. *)
  fun changes (line, snapshot, now) =
    List.app
      (fn {name, text, ...} =>
        let
          val changed =
            case List.find (fn {name = other, ...} => other = name) snapshot of
              SOME {text = was, ...} => was <> text
            | NONE => true
        in
          if changed andalso text <> "fn" then
            (last := NONE; WorldsEvents.send ["@variable_changed", Int.toString line, WorldsEvents.escape name, WorldsEvents.escape text])
          else ()
        end)
      (rev now)

  (* Keeps one snapshot for each frame. An exception can leave a frame without
     calling the exit hook, so the extra snapshots go here. *)
  fun align depth =
    let
      val known = length (!frames)
    in
      if known > depth then frames := List.drop (!frames, known - depth)
      else frames := List.tabulate (depth - known, fn _ => (0, [])) @ !frames
    end

  (* A function can change a ref or an array that an outer frame holds, as
     List.app (fn x => total := !total + x) xs does. The change is sent with
     the line that ran last, which is the line that made it. *)
  fun outerChanges (line, states, snapshots) =
    let
      fun refresh (state, (at, snapshot)) =
        ( at
        , map
            (fn binding as {name, count, text, mutable = true} =>
                (case #lookupVal (debugLocalNameSpace state) name of
                   SOME value =>
                     let
                       val now = {name = name, count = count, text = show value, mutable = true}
                     in
                       changes (line, [binding], [now]); now
                     end
                 | NONE => binding)
              | binding => binding)
            snapshot )
    in
      ListPair.map refresh (states, snapshots)
    end

  (* The line that ran last, in any frame. *)
  val current = ref 0

  fun stop line =
    ( WorldsEvents.send ["@lines_stopped", Int.toString line]
    ; setOnBreakPoint NONE
    ; setOnEntry NONE
    ; setOnExit NONE )

  fun lineStarted line =
    let
      val states = stack ()
      val depth = length states
      val () = align depth
    in
      case (states, !frames) of
        (top :: outer, (previous, snapshot) :: rest) =>
          let
            val now = bindings (top, snapshot)
            val outer = outerChanges (!current, outer, rest)
            fun announce () =
              if !last = SOME (depth, line) then ()
              else if !sent >= limit then stop line
              else (sent := !sent + 1; last := SOME (depth, line); WorldsEvents.send ["@line_started", Int.toString line])
          in
            (* A function's parameters are sent with its first line. *)
            if previous > 0 then (changes (previous, snapshot, now); announce ())
            else (announce (); changes (line, snapshot, now); last := SOME (depth, line));
            frames := (line, now) :: outer;
            current := line
          end
      | _ => ()
    end

  (* A function's last line has run. Inside this hook the local name space
     also holds the enclosing values, so only the frame's own names count. *)
  fun functionExited () =
    let
      val states = stack ()
      val () = align (length states)
    in
      last := NONE;
      case (states, !frames) of
        (top :: _, (line, snapshot) :: rest) =>
          let
            val now = List.filter (fn {name, ...} => List.exists (fn {name = other, ...} => other = name) snapshot) (bindings (top, snapshot))
          in
            if line > 0 then changes (line, snapshot, now) else ();
            frames := rest
          end
      | _ => ()
    end

  fun start () =
    ( setOnBreakPoint (SOME (fn ({file = "main.sml", startLine, ...}, _) => lineStarted startLine | _ => ()))
    ; setOnEntry (SOME (fn _ => last := NONE))
    ; setOnExit (SOME (fn _ => functionExited ())) )
end;
