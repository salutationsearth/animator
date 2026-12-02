//// The Upload SVG button's work: choose a .svg file, and turn it into a draw
//// program in the animator's own language that draws the image line by line.

import gleam/float
import gleam/int
import gleam/list
import gleam/string
import lustre/effect.{type Effect}
import svg.{type Segment, Segment}

// Thickness of every generated line.
const thickness = 2

// The most lines in one list literal. The parser recurses once per element,
// so a very long list can overflow the browser's stack; longer drawings are
// split into several functions of at most this many lines.
const part_size = 100

@external(javascript, "./svg_ffi.mjs", "pickSvgFile")
fn do_pick(on_file: fn(String, Result(String, String)) -> Nil) -> Nil

/// Open a file picker for .svg files. Once one is chosen, dispatch on_file with
/// its name and either its text or why it couldn't be read.
pub fn pick(on_file: fn(String, Result(String, String)) -> msg) -> Effect(msg) {
  effect.from(fn(dispatch) {
    do_pick(fn(name, contents) { dispatch(on_file(name, contents)) })
  })
}

/// A draw program that draws the SVG file's outlines in file order, or a
/// message saying why it can't, to show the user.
pub fn program(
  file_name: String,
  contents: Result(String, String),
) -> Result(String, String) {
  let fail = fn(reason) {
    Error("Upload SVG: couldn't draw " <> file_name <> ": " <> reason)
  }
  case string.ends_with(string.lowercase(file_name), ".svg"), contents {
    False, _ -> fail("only .svg files can be uploaded")
    _, Error(reason) -> fail("the file couldn't be read (" <> reason <> ")")
    True, Ok(text) ->
      case svg.segments(text) {
        Error(reason) -> fail(reason)
        Ok(segments) -> Ok(generate(file_name, segments))
      }
  }
}

// The pen moves at a steady speed, so each line takes time in proportion to
// its length, and the whole drawing takes between 2 and 15 seconds.
fn generate(file_name: String, segments: List(Segment)) -> String {
  let lengths = list.map(segments, length)
  let total = float.sum(lengths)
  let ticks = int.clamp(float.round(total /. 40.0), 20, 150) |> int.to_float
  let #(_, calls) =
    list.map_fold(list.zip(segments, lengths), 0.0, fn(done, pair) {
      let #(Segment(x1, y1, x2, y2), len) = pair
      let start = float.round(done /. total *. ticks)
      let end = float.round({ done +. len } /. total *. ticks)
      let args = list.map([x1, y1, x2, y2, start, end], int.to_string)
      #(done +. len, "    seg(" <> string.join(args, ", ") <> "),")
    })
  let header =
    "// Drawn from "
    <> file_name
    <> " by Upload SVG: "
    <> int.to_string(list.length(segments))
    <> " lines, in the order the file draws them."
  let body = case list.sized_chunk(calls, part_size) {
    [only] -> ["fn draw(shape_slider: Int) -> List(Path) {", ..list_body(only)]
    parts -> {
      let names =
        list.index_map(parts, fn(_, i) { "part_" <> int.to_string(i + 1) })
      [
        "fn draw(shape_slider: Int) -> List(Path) {",
        "  list.flatten([",
        ..list.map(names, fn(name) { "    " <> name <> "()," })
      ]
      |> list.append(["  ])", "}"])
      |> list.append(
        list.zip(names, parts)
        |> list.flat_map(fn(pair) {
          ["", "fn " <> pair.0 <> "() -> List(Path) {", ..list_body(pair.1)]
        }),
      )
    }
  }
  [header, ..body]
  |> list.append([
    "",
    "// A line from (x1, y1) to (x2, y2), drawn between times start and end.",
    "// Its x and y are measured from the canvas's top-left corner, so they",
    "// run from 0 to 1000.",
    "fn seg(x1: Int, y1: Int, x2: Int, y2: Int, start: Int, end: Int) -> Path {",
    "  let a = Point(x1 - 500, y1 - 500)",
    "  let b = Point(x2 - 500, y2 - 500)",
    "  Path(Line(a, b), start, end, " <> int.to_string(thickness) <> ")",
    "}",
    "",
  ])
  |> string.join("\n")
}

// A function body that is a list literal of calls, closing the function.
fn list_body(calls: List(String)) -> List(String) {
  ["  [", ..list.append(calls, ["  ]", "}"])]
}

/// A name for the drawing made from file_name that no drawing in taken has:
/// the file's name without .svg, numbered if that is already used.
pub fn drawing_name(file_name: String, taken: List(String)) -> String {
  let base = case string.ends_with(string.lowercase(file_name), ".svg") {
    True -> string.drop_end(file_name, 4)
    False -> file_name
  }
  unused_name(base, 1, taken)
}

fn unused_name(base: String, n: Int, taken: List(String)) -> String {
  let name = case n {
    1 -> base
    _ -> base <> " " <> int.to_string(n)
  }
  case list.contains(taken, name) {
    True -> unused_name(base, n + 1, taken)
    False -> name
  }
}

fn length(segment: Segment) -> Float {
  let dx = int.to_float(segment.x2 - segment.x1)
  let dy = int.to_float(segment.y2 - segment.y1)
  case float.square_root(dx *. dx +. dy *. dy) {
    Ok(len) -> len
    Error(_) -> 0.0
  }
}
