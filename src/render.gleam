//// Convert each shape into a list of points called a RenderPath.

import geometry
import gleam/float
import gleam/int
import gleam/list
import gleam/string
import shape.{type Path, type Point, Line, Point}

/// One path as canvas.mjs setDrawing consumes it (field by field): the
/// polyline, stroke colour/width, and the start and end times (in tenths of a second)
/// between which the reveal runs — so the renderer's clock needs no shape
/// knowledge.
pub type RenderPath {
  RenderPath(
    points: List(Point),
    thickness: Float,
    color: String,
    start: Float,
    end: Float,
  )
}

// ── The canvas (canvas.mjs) ───────────────────────────────────────────────────

/// Replace the drawing being animated in the page's
/// `<canvas id="animation-canvas">` element. If that element doesn't appear within
/// about 10 seconds, this logs an error to the browser console. This keeps the
/// current time, so a drawing that replaces a finished one appears complete. To
/// animate it from the start, also call reset_clock.
@external(javascript, "./canvas.mjs", "setDrawing")
pub fn set_drawing(paths: List(RenderPath)) -> Nil

/// Set the animation's speed, as a multiple of its normal speed: 1.0 is normal and
/// is where it starts, 0.0 pauses, and a negative rate plays it backward.
/// Time stops at the start of the drawing and when its last path finishes, so
/// playing a finished drawing again takes a call to reset_clock.
@external(javascript, "./canvas.mjs", "setSpeed")
pub fn set_speed(rate: Float) -> Nil

/// Jump the animation back to its start, where the canvas is empty.
@external(javascript, "./canvas.mjs", "resetClock")
pub fn reset_clock() -> Nil

pub fn render_path(path: Path, color: String) -> RenderPath {
  case path.shape {
    Line(a, b) ->
      RenderPath([a, b], path.thickness, color, path.start, path.end)
    // A Flag Maker shape's first outline; render_paths draws all of it.
    shape -> {
      let points = case geometry.pieces(shape) {
        [piece, ..] -> piece.points
        [] -> []
      }
      RenderPath(points, path.thickness, color, path.start, path.end)
    }
  }
}

// ── Flag Maker shapes ─────────────────────────────────────────────────────────

// How far apart the rows of paint that fill a shape are, and how thick each
// row is drawn, so neighbouring rows overlap into solid color.
const fill_spacing = 4.0

const fill_thickness = 5.0

/// Everything that draws a path: a Line is one white RenderPath, as
/// render_path makes it. A Flag Maker shape is the rows of paint that fill it
/// (if it is filled), sweeping from its top to its bottom between the path's
/// start and end times, then its outlines in their colors on top, each traced
/// in turn over the same time.
pub fn render_paths(path: Path) -> List(RenderPath) {
  case path.shape {
    Line(..) -> [render_path(path, "#ffffff")]
    shape -> {
      let pieces = geometry.pieces(shape)
      let fill = case geometry.is_filled(shape) {
        True -> fill_paths(pieces, path)
        False -> []
      }
      list.append(fill, outline_paths(pieces, path))
    }
  }
}

// The fill rows of every piece, top to bottom. Each row of the whole shape
// gets an equal slice of the path's time, in which it paints from left to
// right; at the same height, all pieces' rows paint together.
fn fill_paths(pieces: List(geometry.Piece), path: Path) -> List(RenderPath) {
  let rows =
    list.flat_map(pieces, fn(piece) {
      geometry.fill_rows(piece.points, fill_spacing)
      |> list.map(fn(row) { #(row, css_color(piece.color)) })
    })
  let heights =
    list.map(rows, fn(row) { row.0.0.y })
    |> list.unique
    |> list.sort(float.compare)
  let count = int.to_float(int.max(list.length(heights), 1))
  let slot = fn(i) {
    case path.end >. path.start {
      True ->
        path.start +. { path.end -. path.start } *. int.to_float(i) /. count
      False -> path.start
    }
  }
  let index = list.index_map(heights, fn(y, i) { #(y, i) })
  use #(#(a, b), color) <- list.map(rows)
  let i = case list.key_find(index, a.y) {
    Ok(i) -> i
    Error(_) -> 0
  }
  // Pull each end in by half the row's thickness, so its round cap stays
  // inside the shape.
  let inset = float.min(fill_thickness /. 2.0, { b.x -. a.x } /. 2.0)
  let end = case path.end >. path.start {
    True -> slot(i + 1)
    False -> path.end
  }
  RenderPath(
    [Point(a.x +. inset, a.y), Point(b.x -. inset, b.y)],
    fill_thickness,
    color,
    slot(i),
    end,
  )
}

// The outlines in order, sharing the path's time in proportion to their
// lengths, so the pen moves at a steady speed.
fn outline_paths(pieces: List(geometry.Piece), path: Path) -> List(RenderPath) {
  let lengths = list.map(pieces, fn(piece) { length(piece.points) })
  let total = float.sum(lengths)
  let at = fn(done) {
    case total >. 0.0 && path.end >. path.start {
      True -> path.start +. { path.end -. path.start } *. done /. total
      False -> path.start
    }
  }
  let #(_, paths) =
    list.map_fold(list.zip(pieces, lengths), 0.0, fn(done, pair) {
      let #(piece, len) = pair
      let end = case path.end >. path.start {
        True -> at(done +. len)
        False -> path.end
      }
      #(
        done +. len,
        RenderPath(
          piece.points,
          path.thickness,
          css_color(piece.color),
          at(done),
          end,
        ),
      )
    })
  paths
}

fn length(points: List(Point)) -> Float {
  list.window_by_2(points)
  |> list.fold(0.0, fn(sum, pair) {
    let #(a, b) = pair
    let dx = b.x -. a.x
    let dy = b.y -. a.y
    case float.square_root(dx *. dx +. dy *. dy) {
      Ok(d) -> sum +. d
      Error(_) -> sum
    }
  })
}

/// A color Int (0xRRGGBB) as CSS, such as "#c8102e". Ints outside the range of
/// colors are clamped into it.
pub fn css_color(color: Int) -> String {
  let hex = int.to_base16(int.clamp(color, 0, 0xFFFFFF)) |> string.lowercase
  "#" <> string.pad_start(hex, 6, "0")
}
