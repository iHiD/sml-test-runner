fun greet name =
  print ("Hello, " ^ name ^ "\n")

val () = greet "Ann"
val () = TextIO.output (TextIO.stdOut, "a\ttab\n")
val () = print "no new line"
