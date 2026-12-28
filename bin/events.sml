(* Sends the runner's events, such as @line_started, on the calls pipe.
   Interop opens the pipe again for the world calls. Both flush after every
   line they write, so the events and the calls reach the caller in order. *)
structure WorldsEvents :> sig
  (* Sends one event, such as ["@line_started", "5"]. *)
  val send : string list -> unit
  (* Writes a tab as \t, a new line as \n, a carriage return as \r and a backslash as \\. *)
  val escape : string -> string
end = struct
  val pipe : TextIO.outstream option ref = ref NONE

  fun escape text =
    String.translate
      (fn #"\t" => "\\t" | #"\n" => "\\n" | #"\r" => "\\r" | #"\\" => "\\\\" | c => String.str c)
      text

  (* The pipe opens on the first event, because the build saves this
     structure in .build/program and the run opens its own pipe. *)
  fun opened () =
    case (!pipe, OS.Process.getEnv "INTEROP_CALLS") of
      (SOME stream, _) => SOME stream
    | (NONE, SOME path) => (pipe := SOME (TextIO.openOut path); !pipe)
    | (NONE, NONE) => NONE

  fun send fields =
    case opened () of
      SOME stream => (TextIO.output (stream, String.concatWith "\t" fields ^ "\n"); TextIO.flushOut stream)
    | NONE => ()
end;
