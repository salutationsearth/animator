//// The Flag Maker's color built-ins: named colors bound as Int constants, and
//// rgb for any other color. A color is an RGB Int, as the Flag Maker shapes in
//// shape.gleam take it.
////
//// builtins.global_frame binds these alongside the other built-ins.

import errors.{type EvalError, TypeError}
import evaluator.{type Bindings, type Value, Builtin, VFunc, VInt}
import gleam/dict
import gleam/int
import gleam/list

/// The named colors, as #(name, 0xRRGGBB), in the order the Built-ins panel
/// lists them.
pub const colors = [
  #("black", 0x000000),
  #("white", 0xFFFFFF),
  #("red", 0xC8102E),
  #("dark_red", 0x8B0000),
  #("orange", 0xFF8200),
  #("yellow", 0xFFD100),
  #("gold", 0xFCD116),
  #("green", 0x009A44),
  #("dark_green", 0x006233),
  #("sky_blue", 0x75AADB),
  #("blue", 0x0055A4),
  #("navy", 0x012169),
  #("purple", 0x6A0DAD),
  #("brown", 0x8B4513),
  #("gray", 0x808080),
]

/// The color built-ins, by name.
pub fn builtins() -> Bindings {
  list.map(colors, fn(entry) { #(entry.0, VInt(entry.1)) })
  |> list.append([builtin("rgb", 3, rgb)])
  |> dict.from_list
}

fn builtin(
  name: String,
  num_args: Int,
  run: fn(List(Value)) -> Result(Value, EvalError),
) -> #(String, Value) {
  #(name, VFunc(Builtin(name, num_args, run)))
}

// The color with red, green, and blue amounts r, g, and b, each from 0 to 255
// (others are clamped into that range).
fn rgb(args: List(Value)) -> Result(Value, EvalError) {
  case args {
    [VInt(r), VInt(g), VInt(b)] -> {
      let level = fn(n) { int.clamp(n, 0, 255) }
      Ok(VInt(level(r) * 65_536 + level(g) * 256 + level(b)))
    }
    _ -> Error(TypeError("rgb expects three ints"))
  }
}
