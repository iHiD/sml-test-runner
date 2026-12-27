use "interop.sml";

structure Maze = struct
  fun move () = ignore (Interop.exec "move" [])
  fun turnLeft () = ignore (Interop.exec "turn_left" [])
  fun canMove () = Interop.exec "can_move" [] = "true"
end
