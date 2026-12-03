//// The geometry of the Flag Maker shapes in shape.gleam: the outlines that
//// draw each one, and the rows of paint that fill it.

import gleam/float
import gleam/int
import gleam/list
import shape.{
  type Point, type Shape, Circle, ColorLine, Cross, Flag, Line, Point, Polygon,
  Rect, Saltire, Star, StarGrid, Stripes, Triangle,
}

/// One outline of a shape, in the color it is drawn and filled with. Every
/// piece of a filled shape is a closed ring (its last point is its first).
pub type Piece {
  Piece(points: List(Point), color: Int)
}

// The most bands, star points, and stars a shape may have, so a huge count in
// a drawing can't stall the page.
const max_count = 500

// A star's inner points sit this fraction of the way out to its outer points.
const star_inner_ratio = 0.4

const pi = 3.141592653589793

@external(javascript, "./geometry_ffi.mjs", "sin")
fn sin(x: Float) -> Float

@external(javascript, "./geometry_ffi.mjs", "cos")
fn cos(x: Float) -> Float

/// Whether the shape is painted inside its outline.
pub fn is_filled(shape: Shape) -> Bool {
  case shape {
    Line(..) | ColorLine(..) -> False
    Flag(..) -> True
    Rect(filled:, ..)
    | Stripes(filled:, ..)
    | Star(filled:, ..)
    | StarGrid(filled:, ..)
    | Cross(filled:, ..)
    | Saltire(filled:, ..)
    | Circle(filled:, ..)
    | Triangle(filled:, ..)
    | Polygon(filled:, ..) -> filled
  }
}

/// The outlines that draw the shape, in drawing order.
pub fn pieces(shape: Shape) -> List(Piece) {
  case shape {
    Line(a, b) -> [Piece([a, b], 0xFFFFFF)]
    ColorLine(a, b, color) -> [Piece([a, b], color)]
    Flag(w, h, color) -> [
      Piece(rectangle(Point(0.0 -. w /. 2.0, 0.0 -. h /. 2.0), w, h), color),
    ]
    Rect(corner, w, h, color, _) -> [Piece(rectangle(corner, w, h), color)]
    Stripes(corner, w, h, count, vertical, colors, _) -> {
      let count = int.clamp(count, 1, max_count)
      let colors = case colors {
        [] -> [0xFFFFFF]
        _ -> colors
      }
      let share = fn(size, i) { size *. int.to_float(i) /. int.to_float(count) }
      use i <- list.map(range(0, count - 1))
      let color = case list.drop(colors, i % list.length(colors)) {
        [c, ..] -> c
        [] -> 0xFFFFFF
      }
      case vertical {
        True -> {
          let x = corner.x +. share(w, i)
          Piece(
            rectangle(Point(x, corner.y), share(w, i + 1) -. share(w, i), h),
            color,
          )
        }
        False -> {
          let y = corner.y +. share(h, i)
          Piece(
            rectangle(Point(corner.x, y), w, share(h, i + 1) -. share(h, i)),
            color,
          )
        }
      }
    }
    Star(center, radius, points, color, _) ->
      case star(center, radius, points) {
        [] -> []
        ring -> [Piece(ring, color)]
      }
    StarGrid(corner, w, h, rows, columns, radius, staggered, color, _) ->
      star_centers(
        corner,
        w,
        h,
        int.min(rows, max_count),
        int.min(columns, max_count),
        staggered,
      )
      |> list.filter_map(fn(c) {
        case star(c, radius, 5) {
          [] -> Error(Nil)
          ring -> Ok(Piece(ring, color))
        }
      })
    Cross(corner, w, h, center, t, color, _) -> [
      Piece(cross(corner, w, h, center, t), color),
    ]
    Saltire(corner, w, h, t, color, _) ->
      case w >. 0.0 && h >. 0.0 {
        True -> [Piece(saltire(corner, w, h, t), color)]
        False -> []
      }
    Circle(center, radius, color, _) ->
      case radius >. 0.0 {
        True -> [Piece(circle(center, radius), color)]
        False -> []
      }
    Triangle(a, b, c, color, _) -> [Piece([a, b, c, a], color)]
    Polygon(points, color, _) ->
      case points {
        [first, _, ..] -> [Piece(list.append(points, [first]), color)]
        _ -> []
      }
  }
}

/// The rows of paint that fill a closed ring: horizontal lines spacing apart
/// from its top to its bottom, each running across the inside of the ring.
/// Only rows within the visible canvas (y from -500 to 500) are made.
pub fn fill_rows(ring: List(Point), spacing: Float) -> List(#(Point, Point)) {
  let edges = list.window_by_2(ring)
  let ys = list.map(ring, fn(p) { p.y })
  let top = float.max(list.fold(ys, 1.0e9, float.min), -500.0)
  let bottom = float.min(list.fold(ys, -1.0e9, float.max), 500.0)
  case top <. bottom {
    False -> []
    True -> {
      let count = float.truncate(float.ceiling({ bottom -. top } /. spacing))
      use i <- list.flat_map(range(0, count - 1))
      let y = top +. spacing *. { int.to_float(i) +. 0.5 }
      edges
      |> list.filter_map(fn(edge) {
        let #(a, b) = edge
        case { a.y <=. y && y <. b.y } || { b.y <=. y && y <. a.y } {
          True -> Ok(a.x +. { y -. a.y } *. { b.x -. a.x } /. { b.y -. a.y })
          False -> Error(Nil)
        }
      })
      |> list.sort(float.compare)
      |> list.sized_chunk(2)
      |> list.filter_map(fn(pair) {
        case pair {
          [x1, x2] -> Ok(#(Point(x1, y), Point(x2, y)))
          _ -> Error(Nil)
        }
      })
    }
  }
}

// ── Outlines ──────────────────────────────────────────────────────────────────

// The closed outline of a rectangle with top-left corner at corner, clockwise.
fn rectangle(corner: Point, w: Float, h: Float) -> List(Point) {
  let Point(x, y) = corner
  [
    Point(x, y),
    Point(x +. w, y),
    Point(x +. w, y +. h),
    Point(x, y +. h),
    Point(x, y),
  ]
}

fn star(center: Point, radius: Float, points: Int) -> List(Point) {
  case points < 2 || radius <=. 0.0 {
    True -> []
    False -> {
      let points = int.min(points, max_count)
      let inner = radius *. star_inner_ratio
      use i <- list.map(range(0, 2 * points))
      let r = case i % 2 {
        0 -> radius
        _ -> inner
      }
      let angle = pi *. int.to_float(i) /. int.to_float(points) -. pi /. 2.0
      Point(center.x +. r *. cos(angle), center.y +. r *. sin(angle))
    }
  }
}

// Star centers in rows evenly spaced down the area. Each row spreads columns
// stars evenly across it, except that when staggered every other row holds
// one fewer, set midway between those of the rows around it.
fn star_centers(
  corner: Point,
  w: Float,
  h: Float,
  rows: Int,
  columns: Int,
  staggered: Bool,
) -> List(Point) {
  let frac = fn(n, d) { int.to_float(n) /. int.to_float(d) }
  use row <- list.flat_map(range(0, rows - 1))
  let y = corner.y +. h *. frac(row + 1, rows + 1)
  let xs = case staggered, row % 2 {
    True, 0 ->
      list.map(range(0, columns - 1), fn(c) {
        w *. frac(2 * c + 1, 2 * columns)
      })
    True, _ ->
      list.map(range(0, columns - 2), fn(c) {
        w *. frac(2 * c + 2, 2 * columns)
      })
    False, _ ->
      list.map(range(0, columns - 1), fn(c) { w *. frac(c + 1, columns + 1) })
  }
  list.map(xs, fn(x) { Point(corner.x +. x, y) })
}

// The outline of bars t thick spanning the area and crossing at center.
fn cross(
  corner: Point,
  w: Float,
  h: Float,
  center: Point,
  t: Float,
) -> List(Point) {
  let x0 = corner.x
  let y0 = corner.y
  let x1 = x0 +. w
  let y1 = y0 +. h
  let left = center.x -. t /. 2.0
  let right = center.x +. t /. 2.0
  let top = center.y -. t /. 2.0
  let bottom = center.y +. t /. 2.0
  [
    Point(left, y0),
    Point(right, y0),
    Point(right, top),
    Point(x1, top),
    Point(x1, bottom),
    Point(right, bottom),
    Point(right, y1),
    Point(left, y1),
    Point(left, bottom),
    Point(x0, bottom),
    Point(x0, top),
    Point(left, top),
    Point(left, y0),
  ]
}

// The outline of two diagonal bars t thick from corner to corner. A bar's
// edge meets the top and bottom of the area a from a corner and the sides b
// from a corner, and meets the other bar's edge a beside or b above or below
// the center.
fn saltire(corner: Point, w: Float, h: Float, t: Float) -> List(Point) {
  let diagonal = case float.square_root(w *. w +. h *. h) {
    Ok(d) -> d
    Error(_) -> 0.0
  }
  let a = t /. 2.0 *. diagonal /. h
  let b = t /. 2.0 *. diagonal /. w
  let x0 = corner.x
  let y0 = corner.y
  let x1 = x0 +. w
  let y1 = y0 +. h
  let cx = x0 +. w /. 2.0
  let cy = y0 +. h /. 2.0
  [
    Point(x0, y0),
    Point(x0 +. a, y0),
    Point(cx, cy -. b),
    Point(x1 -. a, y0),
    Point(x1, y0),
    Point(x1, y0 +. b),
    Point(cx +. a, cy),
    Point(x1, y1 -. b),
    Point(x1, y1),
    Point(x1 -. a, y1),
    Point(cx, cy +. b),
    Point(x0 +. a, y1),
    Point(x0, y1),
    Point(x0, y1 -. b),
    Point(cx -. a, cy),
    Point(x0, y0 +. b),
    Point(x0, y0),
  ]
}

// A circle as a polygon with sides about 15 units long (12 to 72 of them).
fn circle(center: Point, radius: Float) -> List(Point) {
  let sides = int.clamp(float.round(2.0 *. pi *. radius /. 15.0), 12, 72)
  use i <- list.map(range(0, sides))
  let angle = 2.0 *. pi *. int.to_float(i) /. int.to_float(sides)
  Point(center.x +. radius *. cos(angle), center.y +. radius *. sin(angle))
}

// The integers from low to high, inclusive.
fn range(low: Int, high: Int) -> List(Int) {
  case low > high {
    True -> []
    False -> int.range(high, low - 1, [], list.prepend)
  }
}
