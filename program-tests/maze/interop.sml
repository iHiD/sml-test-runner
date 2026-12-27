structure Interop :> sig
  (* Sends a call with the line of main.sml that made it, and returns the reply's value. *)
  val exec : string -> string list -> string
  val fromInt : int -> string
end = struct
  (* The runtime's own exit, which raises nothing and runs no atExit function. *)
  fun stop status =
    (TextIO.flushOut TextIO.stdOut; OS.Process.terminate status)

  val pipes : (TextIO.outstream * TextIO.instream) option ref = ref NONE

  (* The test runner compiles main.sml with debugging on, so every function in
     it that is running has an entry here with the line it has reached. *)
  fun callerLine () =
    let
      open PolyML.DebuggerInterface
      fun inMain state =
        let
          val {file, startLine, ...} = debugLocation state
        in
          if file = "main.sml" then SOME startLine else NONE
        end
    in
      case List.mapPartial inMain (debugState (Thread.Thread.self ())) of
        line :: _ => line
      | [] => 0
    end

  fun send (calls, replies) name line args =
    let
      val () = TextIO.output (calls, String.concatWith "\t" (name :: Int.toString line :: args) ^ "\n")
      val () = TextIO.flushOut calls
      val reply =
        case TextIO.inputLine replies of
          SOME text => String.substring (text, 0, size text - 1)
        | NONE => stop OS.Process.failure
    in
      if reply = "done" then stop OS.Process.success
      else if reply = "ok" then ""
      else if String.isPrefix "ok\t" reply then String.extract (reply, 3, NONE)
      else stop OS.Process.failure
    end

  (* The pipes open on the first call, because this file is loaded when the program is built. *)
  fun connect () =
    case (!pipes, OS.Process.getEnv "INTEROP_CALLS", OS.Process.getEnv "INTEROP_REPLIES") of
      (SOME opened, _, _) => opened
    | (NONE, SOME calls, SOME replies) =>
        let
          val calls = TextIO.openOut calls
          val opened = (calls, TextIO.openIn replies)
        in
          pipes := SOME opened;
          ignore (send opened "program_started" 0 []);
          opened
        end
    | _ =>
        ( TextIO.output (TextIO.stdErr, "INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n")
        ; stop OS.Process.failure )

  fun exec name args =
    let
      val line = callerLine ()
    in
      send (connect ()) name line args
    end

  fun fromInt number =
    if number < 0 then "-" ^ Int.toString (~number) else Int.toString number
end
