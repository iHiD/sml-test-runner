fun double n =
  n * 2

val count = 3
val doubled = double count
val total = ref 0
val () = List.app (fn x => total := !total + x) [1, 2]

val () =
  let
    val x = 1
    val x = x + 1
  in
    print (Int.toString x ^ "\n")
  end
