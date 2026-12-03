//// The Flag Maker built-ins: shapes that flags are made of. Each takes Int
//// canvas coordinates (the canvas spans -500 to 500, with y growing downward)
//// and ends with the start and end times of its drawing, and returns the list
//// of Paths that outlines it. A shape's lines are drawn one after another, each
//// taking time in proportion to its length, so the pen moves at a steady speed
//// from start to end.
////
//// builtins.global_frame binds these alongside the other built-ins.

import errors.{type EvalError, TypeError}
import evaluator.{
  type Bindings, type Value, Builtin, VBool, VData, VFunc, VInt, VList,
}
import gleam/dict
import gleam/float
import gleam/int
import gleam/list
import limits

// Thickness of every line a shape draws.
const thickness = 2

// A star's inner points sit this fraction of the way out to its outer points.
const star_inner_ratio = 0.4

const pi = 3.141592653589793

type Pt {
  Pt(x: Float, y: Float)
}

@external(javascript, "./flags_ffi.mjs", "sin")
fn sin(x: Float) -> Float

@external(javascript, "./flags_ffi.mjs", "cos")
fn cos(x: Float) -> Float

/// The Flag Maker built-ins, by name.
pub fn builtins() -> Bindings {
  dict.from_list([
    builtin("flag", 4, fn(args) {
      case args {
        [VInt(w), VInt(h), VInt(start), VInt(end)] ->
          Ok(timed([rectangle(-w / 2, -h / 2, w, h)], start, end))
        _ -> expects("flag", "width, height, start, end (all Ints)")
      }
    }),
    builtin("rect", 6, fn(args) {
      case args {
        [VInt(x), VInt(y), VInt(w), VInt(h), VInt(start), VInt(end)] ->
          Ok(timed([rectangle(x, y, w, h)], start, end))
        _ -> expects("rect", "x, y, width, height, start, end (all Ints)")
      }
    }),
    builtin("stripes", 8, fn(args) {
      case args {
        [
          VInt(x),
          VInt(y),
          VInt(w),
          VInt(h),
          VInt(count),
          VBool(vertical),
          VInt(start),
          VInt(end),
        ] -> {
          limits.charge(count)
          Ok(timed(stripes(x, y, w, h, count, vertical), start, end))
        }
        _ ->
          expects(
            "stripes",
            "x, y, width, height, count (Ints), vertical (a Bool), start, end (Ints)",
          )
      }
    }),
    builtin("star", 6, fn(args) {
      case args {
        [VInt(x), VInt(y), VInt(radius), VInt(points), VInt(start), VInt(end)] -> {
          limits.charge(points)
          Ok(timed([star(x, y, radius, points)], start, end))
        }
        _ -> expects("star", "x, y, radius, points, start, end (all Ints)")
      }
    }),
    builtin("star_grid", 10, fn(args) {
      case args {
        [
          VInt(x),
          VInt(y),
          VInt(w),
          VInt(h),
          VInt(rows),
          VInt(columns),
          VInt(radius),
          VBool(staggered),
          VInt(start),
          VInt(end),
        ] -> {
          limits.charge(int.max(rows, 0) * int.max(columns, 0))
          let centers = star_centers(x, y, w, h, rows, columns, staggered)
          Ok(timed(
            list.map(centers, fn(c) { star(c.0, c.1, radius, 5) }),
            start,
            end,
          ))
        }
        _ ->
          expects(
            "star_grid",
            "x, y, width, height, rows, columns, radius (Ints), staggered (a Bool), start, end (Ints)",
          )
      }
    }),
    builtin("cross", 8, fn(args) {
      case args {
        [
          VInt(x),
          VInt(y),
          VInt(w),
          VInt(h),
          VInt(t),
          VInt(center_x),
          VInt(start),
          VInt(end),
        ] -> Ok(timed([cross(x, y, w, h, t, center_x)], start, end))
        _ ->
          expects(
            "cross",
            "x, y, width, height, thickness, center_x, start, end (all Ints)",
          )
      }
    }),
    builtin("saltire", 7, fn(args) {
      case args {
        [VInt(x), VInt(y), VInt(w), VInt(h), VInt(t), VInt(start), VInt(end)] ->
          Ok(timed([saltire(x, y, w, h, t)], start, end))
        _ ->
          expects(
            "saltire",
            "x, y, width, height, thickness, start, end (all Ints)",
          )
      }
    }),
    builtin("circle", 5, fn(args) {
      case args {
        [VInt(x), VInt(y), VInt(radius), VInt(start), VInt(end)] ->
          Ok(timed([circle(x, y, radius)], start, end))
        _ -> expects("circle", "x, y, radius, start, end (all Ints)")
      }
    }),
    builtin("triangle", 8, fn(args) {
      case args {
        [
          VInt(x1),
          VInt(y1),
          VInt(x2),
          VInt(y2),
          VInt(x3),
          VInt(y3),
          VInt(start),
          VInt(end),
        ] ->
          Ok(timed(
            [ints([#(x1, y1), #(x2, y2), #(x3, y3), #(x1, y1)])],
            start,
            end,
          ))
        _ ->
          expects("triangle", "x1, y1, x2, y2, x3, y3, start, end (all Ints)")
      }
    }),
  ])
}

fn builtin(
  name: String,
  num_args: Int,
  run: fn(List(Value)) -> Result(Value, EvalError),
) -> #(String, Value) {
  #(name, VFunc(Builtin(name, num_args, run)))
}

fn expects(name: String, what: String) -> Result(a, EvalError) {
  Error(TypeError(name <> " expects " <> what))
}

// ── Shapes, as polylines ──────────────────────────────────────────────────────

fn ints(points: List(#(Int, Int))) -> List(Pt) {
  list.map(points, fn(p) { Pt(int.to_float(p.0), int.to_float(p.1)) })
}

// The outline of the rectangle with top-left corner (x, y), clockwise.
fn rectangle(x: Int, y: Int, w: Int, h: Int) -> List(Pt) {
  ints([#(x, y), #(x + w, y), #(x + w, y + h), #(x, y + h), #(x, y)])
}

// The area's outline, then the lines between its count equal bands.
fn stripes(
  x: Int,
  y: Int,
  w: Int,
  h: Int,
  count: Int,
  vertical: Bool,
) -> List(List(Pt)) {
  let dividers =
    range(1, count - 1)
    |> list.map(fn(i) {
      case vertical {
        True -> {
          let bx = x + w * i / count
          ints([#(bx, y), #(bx, y + h)])
        }
        False -> {
          let by = y + h * i / count
          ints([#(x, by), #(x + w, by)])
        }
      }
    })
  [rectangle(x, y, w, h), ..dividers]
}

// The outline of a star centered on (x, y) with its first point straight up.
fn star(x: Int, y: Int, radius: Int, points: Int) -> List(Pt) {
  case points < 2 || radius <= 0 {
    True -> []
    False -> {
      let outer = int.to_float(radius)
      let inner = outer *. star_inner_ratio
      range(0, 2 * points)
      |> list.map(fn(i) {
        let r = case i % 2 {
          0 -> outer
          _ -> inner
        }
        let angle = pi *. int.to_float(i) /. int.to_float(points) -. pi /. 2.0
        Pt(
          int.to_float(x) +. r *. cos(angle),
          int.to_float(y) +. r *. sin(angle),
        )
      })
    }
  }
}

// Star centers in rows evenly spaced down the area. Each row spreads columns
// stars evenly across it, except that when staggered every other row holds
// one fewer star, set midway between those of the rows around it.
fn star_centers(
  x: Int,
  y: Int,
  w: Int,
  h: Int,
  rows: Int,
  columns: Int,
  staggered: Bool,
) -> List(#(Int, Int)) {
  use row <- list.flat_map(range(0, rows - 1))
  let cy = y + h * { row + 1 } / { rows + 1 }
  case staggered, row % 2 {
    True, 0 ->
      list.map(range(0, columns - 1), fn(c) {
        #(x + w * { 2 * c + 1 } / { 2 * columns }, cy)
      })
    True, _ ->
      list.map(range(0, columns - 2), fn(c) {
        #(x + w * { 2 * c + 2 } / { 2 * columns }, cy)
      })
    False, _ ->
      list.map(range(0, columns - 1), fn(c) {
        #(x + w * { c + 1 } / { columns + 1 }, cy)
      })
  }
}

// The outline of a cross of bars t thick spanning the area, its vertical bar
// centered on center_x and its horizontal bar on the area's middle.
fn cross(x: Int, y: Int, w: Int, h: Int, t: Int, center_x: Int) -> List(Pt) {
  let left = center_x - t / 2
  let right = left + t
  let top = y + h / 2 - t / 2
  let bottom = top + t
  ints([
    #(left, y),
    #(right, y),
    #(right, top),
    #(x + w, top),
    #(x + w, bottom),
    #(right, bottom),
    #(right, y + h),
    #(left, y + h),
    #(left, bottom),
    #(x, bottom),
    #(x, top),
    #(left, top),
    #(left, y),
  ])
}

// The outline of two diagonal bars t thick from corner to corner of the area.
// A bar's edge meets the top and bottom of the area a from the corner, and the
// sides b from the corner; it meets the other bar's edge a to the side of the
// center, or b above or below it.
fn saltire(x: Int, y: Int, w: Int, h: Int, t: Int) -> List(Pt) {
  case w <= 0 || h <= 0 {
    True -> []
    False -> {
      let fw = int.to_float(w)
      let fh = int.to_float(h)
      let half = int.to_float(t) /. 2.0
      let diagonal = case float.square_root(fw *. fw +. fh *. fh) {
        Ok(d) -> d
        Error(_) -> 0.0
      }
      let a = half *. diagonal /. fh
      let b = half *. diagonal /. fw
      let x0 = int.to_float(x)
      let y0 = int.to_float(y)
      let x1 = x0 +. fw
      let y1 = y0 +. fh
      let cx = x0 +. fw /. 2.0
      let cy = y0 +. fh /. 2.0
      [
        Pt(x0, y0),
        Pt(x0 +. a, y0),
        Pt(cx, cy -. b),
        Pt(x1 -. a, y0),
        Pt(x1, y0),
        Pt(x1, y0 +. b),
        Pt(cx +. a, cy),
        Pt(x1, y1 -. b),
        Pt(x1, y1),
        Pt(x1 -. a, y1),
        Pt(cx, cy +. b),
        Pt(x0 +. a, y1),
        Pt(x0, y1),
        Pt(x0, y1 -. b),
        Pt(cx -. a, cy),
        Pt(x0, y0 +. b),
        Pt(x0, y0),
      ]
    }
  }
}

// A circle as a polygon, with sides about 15 canvas units long (12 to 72).
fn circle(x: Int, y: Int, radius: Int) -> List(Pt) {
  case radius <= 0 {
    True -> []
    False -> {
      let r = int.to_float(radius)
      let sides = int.clamp(radius * 2 * 314 / 100 / 15, 12, 72)
      range(0, sides)
      |> list.map(fn(i) {
        let angle = 2.0 *. pi *. int.to_float(i) /. int.to_float(sides)
        Pt(
          int.to_float(x) +. r *. cos(angle),
          int.to_float(y) +. r *. sin(angle),
        )
      })
    }
  }
}

// The integers from low to high, inclusive.
fn range(low: Int, high: Int) -> List(Int) {
  case low > high {
    True -> []
    False -> int.range(high, low - 1, [], list.prepend)
  }
}

// ── Paths ─────────────────────────────────────────────────────────────────────

// The polylines' segments as Paths, in order, sharing the time from start to
// end in proportion to their lengths. If end <= start, each appears at once.
fn timed(polylines: List(List(Pt)), start: Int, end: Int) -> Value {
  let segments =
    list.flat_map(polylines, fn(points) {
      list.window_by_2(points)
      |> list.map(fn(pair) {
        let #(a, b) = pair
        #(round(a), round(b))
      })
      |> list.filter(fn(pair) { pair.0 != pair.1 })
    })
  limits.charge(list.length(segments))
  let lengths = list.map(segments, fn(s) { length(s.0, s.1) })
  let total = float.sum(lengths)
  let span = int.to_float(end - start)
  let time = fn(done) {
    case total >. 0.0 && end > start {
      True -> start + float.round(span *. done /. total)
      False -> start
    }
  }
  let #(_, paths) =
    list.map_fold(list.zip(segments, lengths), 0.0, fn(done, pair) {
      let #(#(a, b), len) = pair
      let path_end = case end > start {
        True -> time(done +. len)
        False -> end
      }
      #(done +. len, path(a, b, time(done), path_end))
    })
  VList(paths)
}

fn round(p: Pt) -> #(Int, Int) {
  #(float.round(p.x), float.round(p.y))
}

fn length(a: #(Int, Int), b: #(Int, Int)) -> Float {
  let dx = int.to_float(b.0 - a.0)
  let dy = int.to_float(b.1 - a.1)
  case float.square_root(dx *. dx +. dy *. dy) {
    Ok(len) -> len
    Error(_) -> 0.0
  }
}

fn path(a: #(Int, Int), b: #(Int, Int), start: Int, end: Int) -> Value {
  let point = fn(p: #(Int, Int)) { VData("Point", [VInt(p.0), VInt(p.1)]) }
  VData("Path", [
    VData("Line", [point(a), point(b)]),
    VInt(start),
    VInt(end),
    VInt(thickness),
  ])
}
