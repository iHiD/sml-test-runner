open Maze

fun walk 0 = ()
  | walk steps = (
      move ();
      walk (steps - 1)
    )

fun share steps = 10 div steps

val () = (
  print "Starting\n";
  walk 2;
  if canMove () then move () else turnLeft ();
  print (Int.toString (share 0))
)
