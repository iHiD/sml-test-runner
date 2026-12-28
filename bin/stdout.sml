(* Sends each print as @stdout_written, with the line of main.sml that printed
   it. The text still reaches stdout, and the caller removes the text that an
   event has already sent.

   The build compiles main.sml with Poly/ML's debugging on, so every function of
   main.sml that is running has an entry in the debugger's stack, with the line
   it has reached. The newest entry is the line that printed. *)
structure WorldsStdout :> sig
  val start : unit -> unit
end = struct
  open PolyML.DebuggerInterface

  fun printingLine () =
    let
      fun inMain state =
        case debugLocation state of
          {file = "main.sml", startLine, ...} => SOME startLine
        | _ => NONE
    in
      case List.mapPartial inMain (debugState (Thread.Thread.self ())) of
        line :: _ => Int.toString line
      | [] => ""
    end

  (* Puts a writer behind TextIO.stdOut, which print and TextIO.output both reach. *)
  fun start () =
    let
      val original = TextIO.getOutstream TextIO.stdOut

      fun write slice =
        let
          val text = CharVectorSlice.vector slice
        in
          WorldsEvents.send ["@stdout_written", printingLine (), WorldsEvents.escape text];
          TextIO.StreamIO.output (original, text);
          TextIO.StreamIO.flushOut original;
          size text
        end

      val writer = TextPrimIO.WR
        { name = "stdout", chunkSize = 4096, writeVec = SOME write, writeArr = NONE,
          writeVecNB = NONE, writeArrNB = NONE, block = NONE, canOutput = NONE,
          getPos = NONE, setPos = NONE, endPos = NONE, verifyPos = NONE,
          close = fn () => TextIO.StreamIO.closeOut original, ioDesc = NONE }
    in
      TextIO.setOutstream (TextIO.stdOut, TextIO.StreamIO.mkOutstream (writer, IO.NO_BUF))
    end
end;
