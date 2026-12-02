//// Reading an SVG image as the straight line segments the animator can draw.
////
//// The document is walked the way a browser paints it: groups pass their
//// transforms, paint, and clip paths down to their children, and <use> draws a
//// copy of the element it names. Every painted shape (line, polyline, polygon,
//// rect, circle, ellipse, and path with M, L, H, V, C, S, Q, T, A, and Z)
//// becomes the outline of what it paints: the edge of its fill, the edges of a
//// wide stroke, or the middle of a thin one. Parts hidden under a later filled
//// shape, or outside a clip path or the viewBox, are left out. Curves are
//// approximated by short straight lines, and the viewBox is scaled and
//// centered to fit the canvas. Colors, text, images, and gradients are skipped.

import gleam/dict.{type Dict}
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string

/// A straight line on the canvas, in whole canvas units measured from its
/// top-left corner: x and y each run from 0 to 1000.
pub type Segment {
  Segment(x1: Int, y1: Int, x2: Int, y2: Int)
}

/// An element of the SVG document, as svg_ffi.mjs reads it. A style attribute's
/// declarations are already merged into attrs.
pub type Node {
  Node(tag: String, attrs: List(#(String, String)), children: List(Node))
}

/// The most segments an image may become, which keeps the generated program
/// well inside the interpreter's step limit.
pub const max_segments = 3000

// The side of the square, centered on the canvas, that the viewBox is fit into.
const fit_size = 900.0

// A stroke at least this wide on the canvas is drawn as the outline of the
// band it paints; a thinner one is drawn as a single line down its middle.
const wide_stroke = 6.0

// How near (in canvas units) a point must be to a clip path's edge to count as
// inside it, and how far to either side of a line occlusion looks.
const tolerance = 0.5

const pi = 3.141592653589793

type Pt {
  Pt(x: Float, y: Float)
}

type Piece {
  Straight(from: Pt, to: Pt)
  Quadratic(p0: Pt, p1: Pt, p2: Pt)
  Cubic(p0: Pt, p1: Pt, p2: Pt, p3: Pt)
}

// A connected run of pieces. A closed one ends where it starts.
type Subpath {
  Subpath(pieces: List(Piece), closed: Bool)
}

// The affine map (x, y) -> (a x + c y + e, b x + d y + f).
type Matrix {
  Matrix(a: Float, b: Float, c: Float, d: Float, e: Float, f: Float)
}

// A region a clip path keeps, in the coordinates of the root <svg>.
type Clip {
  Clip(subpaths: List(Subpath), even_odd: Bool)
}

// What an element passes down to its children.
type Paint {
  Paint(
    matrix: Matrix,
    fill: Bool,
    even_odd: Bool,
    stroke: Bool,
    width: Float,
    clips: List(Clip),
  )
}

// One painted shape, in the coordinates of the root <svg>.
type Item {
  Item(
    subpaths: List(Subpath),
    fill: Bool,
    even_odd: Bool,
    stroke: Bool,
    width: Float,
    clips: List(Clip),
  )
}

// A filled area as the edges of its polygons, with their bounding box.
type Region {
  Region(edges: List(#(Pt, Pt)), even_odd: Bool, box: Box)
}

type Box {
  Box(min_x: Float, min_y: Float, max_x: Float, max_y: Float)
}

// One item ready to cut into segments: the polylines it draws, the edges of
// its clip paths (drawn where they cut through what it paints), the clip
// regions that must all contain them, the area it hides of itself (the inside
// of its own fill or band), and the area it hides of the items before it.
type Flat {
  Flat(
    outlines: List(List(Pt)),
    clip_outlines: List(List(Pt)),
    clips: List(Region),
    self_cover: List(Region),
    cover: List(Region),
  )
}

@external(javascript, "./svg_ffi.mjs", "parseSvg")
fn parse_svg(text: String) -> Result(Node, String)

@external(javascript, "./svg_ffi.mjs", "scan")
fn scan(text: String) -> List(String)

@external(javascript, "./svg_ffi.mjs", "parseNumber")
fn parse_number(text: String) -> Result(Float, Nil)

@external(javascript, "./svg_ffi.mjs", "transforms")
fn transforms(text: String) -> List(#(String, List(Float)))

@external(javascript, "./svg_ffi.mjs", "cos")
fn cos(x: Float) -> Float

@external(javascript, "./svg_ffi.mjs", "sin")
fn sin(x: Float) -> Float

@external(javascript, "./svg_ffi.mjs", "tan")
fn tan(x: Float) -> Float

@external(javascript, "./svg_ffi.mjs", "atan2")
fn atan2(y: Float, x: Float) -> Float

/// The segments that draw an SVG document's outlines, in file order, or the
/// reason it can't be drawn.
pub fn segments(text: String) -> Result(List(Segment), String) {
  use root <- result.try(parse_svg(text))
  let ids = index_ids(root, dict.new())
  let paint = Paint(identity, True, False, False, 1.0, [])
  case walk(root, paint, ids, 0) {
    [] ->
      Error(
        "it has no outlines to draw (looked for line, polyline, polygon, rect, circle, ellipse, and path)",
      )
    items -> fit(items, view_box(root.attrs))
  }
}

// ── The document ──────────────────────────────────────────────────────────────

fn index_ids(node: Node, ids: Dict(String, Node)) -> Dict(String, Node) {
  let ids = case list.key_find(node.attrs, "id") {
    Ok(id) -> dict.insert(ids, id, node)
    Error(_) -> ids
  }
  list.fold(node.children, ids, fn(ids, child) { index_ids(child, ids) })
}

// The painted shapes of node and its descendants, in paint order. depth bounds
// chains of <use>, so a file that uses itself can't loop forever.
fn walk(
  node: Node,
  paint: Paint,
  ids: Dict(String, Node),
  depth: Int,
) -> List(Item) {
  let attrs = node.attrs
  case attribute(attrs, "display") == "none" || depth > 32 {
    True -> []
    False -> {
      let paint = inherit(paint, attrs)
      let paint = case clip_target(attrs, ids) {
        Ok(target) ->
          Paint(..paint, clips: [
            clip_region(target, paint, ids, depth),
            ..paint.clips
          ])
        Error(_) -> paint
      }
      case node.tag {
        "svg" | "g" | "a" | "switch" ->
          list.flat_map(node.children, walk(_, paint, ids, depth + 1))
        "use" ->
          case dict.get(ids, reference(attribute(attrs, "href"))) {
            Error(_) -> []
            Ok(target) -> {
              let shift = translate(number(attrs, "x"), number(attrs, "y"))
              let paint = Paint(..paint, matrix: multiply(paint.matrix, shift))
              let target = case target.tag {
                "symbol" -> Node("g", target.attrs, target.children)
                _ -> target
              }
              walk(target, paint, ids, depth + 1)
            }
          }
        tag -> {
          let fill = paint.fill && tag != "line"
          case shape_subpaths(tag, attrs), fill || paint.stroke {
            [], _ | _, False -> []
            subpaths, True -> [
              Item(
                list.map(subpaths, map_subpath(_, apply(paint.matrix, _))),
                fill,
                paint.even_odd,
                paint.stroke,
                paint.width *. matrix_scale(paint.matrix),
                paint.clips,
              ),
            ]
          }
        }
      }
    }
  }
}

// Paint passed down through an element with these attributes.
fn inherit(paint: Paint, attrs: List(#(String, String))) -> Paint {
  let painted = fn(name, inherited) {
    case list.key_find(attrs, name) {
      Ok("none") | Ok("transparent") -> False
      Ok(_) -> True
      Error(_) -> inherited
    }
  }
  Paint(
    ..paint,
    matrix: multiply(
      paint.matrix,
      parse_transform(attribute(attrs, "transform")),
    ),
    fill: painted("fill", paint.fill),
    even_odd: case attribute(attrs, "fill-rule") {
      "evenodd" -> True
      "nonzero" -> False
      _ -> paint.even_odd
    },
    stroke: painted("stroke", paint.stroke),
    width: parse_number(attribute(attrs, "stroke-width"))
      |> result.unwrap(paint.width),
  )
}

// The <clipPath> an element's clip-path attribute names.
fn clip_target(
  attrs: List(#(String, String)),
  ids: Dict(String, Node),
) -> Result(Node, Nil) {
  case dict.get(ids, reference(attribute(attrs, "clip-path"))) {
    Ok(Node("clipPath", ..) as target) -> Ok(target)
    _ -> Error(Nil)
  }
}

// The area a <clipPath> keeps, in the user space of the element it clips.
fn clip_region(
  clip_path: Node,
  paint: Paint,
  ids: Dict(String, Node),
  depth: Int,
) -> Clip {
  let matrix =
    multiply(
      paint.matrix,
      parse_transform(attribute(clip_path.attrs, "transform")),
    )
  let shape_paint = Paint(matrix, True, False, False, 1.0, [])
  let items =
    list.flat_map(clip_path.children, walk(_, shape_paint, ids, depth + 1))
  let even_odd =
    list.any(clip_path.children, fn(child) {
      attribute(child.attrs, "clip-rule") == "evenodd"
    })
  Clip(list.flat_map(items, fn(item) { item.subpaths }), even_odd)
}

// The id in a reference like "#star" or "url(#star)".
fn reference(text: String) -> String {
  case text {
    "url(#" <> rest -> drop_suffix(rest, ")")
    "url('#" <> rest -> drop_suffix(rest, "')")
    "url(\"#" <> rest -> drop_suffix(rest, "\")")
    "#" <> rest -> rest
    _ -> ""
  }
}

fn drop_suffix(text: String, suffix: String) -> String {
  case string.ends_with(text, suffix) {
    True -> string.drop_end(text, string.length(suffix))
    False -> text
  }
}

// The root's viewBox, or its width and height, as #(x, y, width, height).
fn view_box(
  attrs: List(#(String, String)),
) -> Option(#(Float, Float, Float, Float)) {
  let size = #(number(attrs, "width"), number(attrs, "height"))
  case list.filter_map(scan(attribute(attrs, "viewBox")), parse_number), size {
    [x, y, w, h], _ if w >. 0.0 && h >. 0.0 -> Some(#(x, y, w, h))
    _, #(w, h) if w >. 0.0 && h >. 0.0 -> Some(#(0.0, 0.0, w, h))
    _, _ -> None
  }
}

fn attribute(attrs: List(#(String, String)), name: String) -> String {
  list.key_find(attrs, name) |> result.unwrap("")
}

// A numeric attribute, which SVG treats as 0 when it is missing.
fn number(attrs: List(#(String, String)), name: String) -> Float {
  parse_number(attribute(attrs, name)) |> result.unwrap(0.0)
}

// ── Transforms ────────────────────────────────────────────────────────────────

const identity = Matrix(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)

fn translate(x: Float, y: Float) -> Matrix {
  Matrix(1.0, 0.0, 0.0, 1.0, x, y)
}

fn parse_transform(text: String) -> Matrix {
  use m, #(name, args) <- list.fold(transforms(text), identity)
  let radians = fn(degrees) { degrees *. pi /. 180.0 }
  let t = case name, args {
    "matrix", [a, b, c, d, e, f] -> Matrix(a, b, c, d, e, f)
    "translate", [x] -> translate(x, 0.0)
    "translate", [x, y] -> translate(x, y)
    "scale", [s] -> Matrix(s, 0.0, 0.0, s, 0.0, 0.0)
    "scale", [sx, sy] -> Matrix(sx, 0.0, 0.0, sy, 0.0, 0.0)
    "rotate", [a] -> rotation(radians(a))
    "rotate", [a, x, y] ->
      multiply(
        translate(x, y),
        multiply(rotation(radians(a)), translate(0.0 -. x, 0.0 -. y)),
      )
    "skewX", [a] -> Matrix(1.0, 0.0, tan(radians(a)), 1.0, 0.0, 0.0)
    "skewY", [a] -> Matrix(1.0, tan(radians(a)), 0.0, 1.0, 0.0, 0.0)
    _, _ -> identity
  }
  multiply(m, t)
}

fn rotation(angle: Float) -> Matrix {
  Matrix(cos(angle), sin(angle), 0.0 -. sin(angle), cos(angle), 0.0, 0.0)
}

// The map that applies n first, then m.
fn multiply(m: Matrix, n: Matrix) -> Matrix {
  Matrix(
    m.a *. n.a +. m.c *. n.b,
    m.b *. n.a +. m.d *. n.b,
    m.a *. n.c +. m.c *. n.d,
    m.b *. n.c +. m.d *. n.d,
    m.a *. n.e +. m.c *. n.f +. m.e,
    m.b *. n.e +. m.d *. n.f +. m.f,
  )
}

fn apply(m: Matrix, p: Pt) -> Pt {
  Pt(m.a *. p.x +. m.c *. p.y +. m.e, m.b *. p.x +. m.d *. p.y +. m.f)
}

// How much the map scales lengths, on average, which scales stroke widths.
fn matrix_scale(m: Matrix) -> Float {
  sqrt(float.absolute_value(m.a *. m.d -. m.b *. m.c))
}

fn map_subpath(subpath: Subpath, f: fn(Pt) -> Pt) -> Subpath {
  Subpath(list.map(subpath.pieces, map_piece(_, f)), subpath.closed)
}

fn map_piece(piece: Piece, f: fn(Pt) -> Pt) -> Piece {
  case piece {
    Straight(a, b) -> Straight(f(a), f(b))
    Quadratic(a, b, c) -> Quadratic(f(a), f(b), f(c))
    Cubic(a, b, c, d) -> Cubic(f(a), f(b), f(c), f(d))
  }
}

// ── Shapes ────────────────────────────────────────────────────────────────────

fn shape_subpaths(
  tag: String,
  attrs: List(#(String, String)),
) -> List(Subpath) {
  let num = fn(name) { number(attrs, name) }
  case tag {
    "line" -> [
      Subpath(
        [Straight(Pt(num("x1"), num("y1")), Pt(num("x2"), num("y2")))],
        False,
      ),
    ]
    "polyline" -> polyline(point_list(attribute(attrs, "points")), False)
    "polygon" -> polyline(point_list(attribute(attrs, "points")), True)
    "rect" -> rect(num("x"), num("y"), num("width"), num("height"), attrs)
    "circle" -> ellipse(Pt(num("cx"), num("cy")), num("r"), num("r"))
    "ellipse" -> ellipse(Pt(num("cx"), num("cy")), num("rx"), num("ry"))
    "path" -> path_subpaths(scan(attribute(attrs, "d")))
    _ -> []
  }
}

fn point_list(text: String) -> List(Pt) {
  scan(text)
  |> list.filter_map(parse_number)
  |> list.sized_chunk(2)
  |> list.filter_map(fn(pair) {
    case pair {
      [x, y] -> Ok(Pt(x, y))
      _ -> Error(Nil)
    }
  })
}

fn polyline(points: List(Pt), closed: Bool) -> List(Subpath) {
  case points, closed {
    [_, _, ..], False -> [Subpath(chain(points), False)]
    [first, _, ..], True -> [Subpath(chain(list.append(points, [first])), True)]
    _, _ -> []
  }
}

fn chain(points: List(Pt)) -> List(Piece) {
  list.window_by_2(points) |> list.map(fn(pair) { Straight(pair.0, pair.1) })
}

// A rectangle, with corners rounded into quarter ellipses rx wide and ry tall.
fn rect(
  x: Float,
  y: Float,
  w: Float,
  h: Float,
  attrs: List(#(String, String)),
) -> List(Subpath) {
  let given = fn(name) {
    case parse_number(attribute(attrs, name)) {
      Ok(r) if r >. 0.0 -> Ok(r)
      _ -> Error(Nil)
    }
  }
  let #(rx, ry) = case given("rx"), given("ry") {
    Ok(rx), Ok(ry) -> #(rx, ry)
    Ok(r), Error(_) | Error(_), Ok(r) -> #(r, r)
    Error(_), Error(_) -> #(0.0, 0.0)
  }
  let rx = float.min(rx, w /. 2.0)
  let ry = float.min(ry, h /. 2.0)
  let corner = fn(cx, cy, from) {
    arc_cubics(Pt(cx, cy), rx, ry, 0.0, from, pi /. 2.0)
  }
  case w >. 0.0 && h >. 0.0 {
    False -> []
    True ->
      [
        Subpath(
          list.flatten([
            [Straight(Pt(x +. rx, y), Pt(x +. w -. rx, y))],
            corner(x +. w -. rx, y +. ry, 0.0 -. pi /. 2.0),
            [Straight(Pt(x +. w, y +. ry), Pt(x +. w, y +. h -. ry))],
            corner(x +. w -. rx, y +. h -. ry, 0.0),
            [Straight(Pt(x +. w -. rx, y +. h), Pt(x +. rx, y +. h))],
            corner(x +. rx, y +. h -. ry, pi /. 2.0),
            [Straight(Pt(x, y +. h -. ry), Pt(x, y +. ry))],
            corner(x +. rx, y +. ry, pi),
          ]),
          True,
        ),
      ]
      |> list.map(drop_empty)
  }
}

fn ellipse(center: Pt, rx: Float, ry: Float) -> List(Subpath) {
  case rx >. 0.0 && ry >. 0.0 {
    True -> [Subpath(arc_cubics(center, rx, ry, 0.0, 0.0, 2.0 *. pi), True)]
    False -> []
  }
}

// Cubic curves along the ellipse with radii rx and ry, rotated by phi, from
// angle start through angle sweep (radians, either direction), in pieces of
// at most a quarter turn.
fn arc_cubics(
  center: Pt,
  rx: Float,
  ry: Float,
  phi: Float,
  start: Float,
  sweep: Float,
) -> List(Piece) {
  case rx <=. 0.0 || ry <=. 0.0 {
    True -> []
    False -> {
      let n =
        int.max(
          1,
          float.truncate(float.ceiling(
            float.absolute_value(sweep) /. { pi /. 2.0 } -. 0.000001,
          )),
        )
      let delta = sweep /. int.to_float(n)
      let k = 4.0 /. 3.0 *. tan(delta /. 4.0)
      let place = fn(ux, uy) {
        Pt(
          center.x +. cos(phi) *. rx *. ux -. sin(phi) *. ry *. uy,
          center.y +. sin(phi) *. rx *. ux +. cos(phi) *. ry *. uy,
        )
      }
      use i <- list.map(range(0, n - 1))
      let a = start +. delta *. int.to_float(i)
      let b = a +. delta
      Cubic(
        place(cos(a), sin(a)),
        place(cos(a) -. k *. sin(a), sin(a) +. k *. cos(a)),
        place(cos(b) +. k *. sin(b), sin(b) -. k *. cos(b)),
        place(cos(b), sin(b)),
      )
    }
  }
}

fn drop_empty(subpath: Subpath) -> Subpath {
  Subpath(
    list.filter(subpath.pieces, fn(piece) {
      case piece {
        Straight(a, b) -> a != b
        _ -> True
      }
    }),
    subpath.closed,
  )
}

// The integers from low to high, inclusive.
fn range(low: Int, high: Int) -> List(Int) {
  case low > high {
    True -> []
    False -> int.range(high, low - 1, [], list.prepend)
  }
}

// ── Paths ─────────────────────────────────────────────────────────────────────

// Where the pen is while reading path data: its point, the start of the current
// subpath, the control point a following S or T reflects, the current
// subpath's pieces, and the subpaths already finished (both newest first).
type Pen {
  Pen(
    at: Pt,
    start: Pt,
    reflect: Option(#(String, Pt)),
    pieces: List(Piece),
    done: List(Subpath),
  )
}

fn path_subpaths(tokens: List(String)) -> List(Subpath) {
  let origin = Pt(0.0, 0.0)
  path_loop(tokens, "", Pen(origin, origin, None, [], []))
  |> finish(False)
  |> fn(pen: Pen) { list.reverse(pen.done) }
}

// End the current subpath, if it has any pieces.
fn finish(pen: Pen, closed: Bool) -> Pen {
  case pen.pieces {
    [] -> pen
    pieces ->
      Pen(..pen, pieces: [], done: [
        Subpath(list.reverse(pieces), closed),
        ..pen.done
      ])
  }
}

// Follow the pen through the path data. Numbers repeat the latest command.
// Data the commands can't read ends the path, keeping what came before it.
fn path_loop(tokens: List(String), command: String, pen: Pen) -> Pen {
  case tokens {
    [] -> pen
    ["Z", ..rest] | ["z", ..rest] -> {
      let pen = Pen(..pen, pieces: [Straight(pen.at, pen.start), ..pen.pieces])
      path_loop(
        rest,
        "Z",
        Pen(..finish(pen, True), at: pen.start, reflect: None),
      )
    }
    [token, ..rest] ->
      case parse_number(token) {
        Error(_) -> path_loop(rest, token, pen)
        Ok(_) ->
          case path_step(command, tokens, pen) {
            Error(_) -> pen
            Ok(#(rest, command, pen)) -> path_loop(rest, command, pen)
          }
      }
  }
}

// One command's worth of numbers: what is left of the tokens, the command that
// further numbers repeat, and the pen after drawing.
fn path_step(
  command: String,
  tokens: List(String),
  pen: Pen,
) -> Result(#(List(String), String, Pen), Nil) {
  let at = pen.at
  let relative = string.lowercase(command) == command
  let point = fn(x, y) {
    case relative {
      True -> Pt(at.x +. x, at.y +. y)
      False -> Pt(x, y)
    }
  }
  // The control point an S or T reflects through the current point: the last
  // one of the same kind, or else the current point itself.
  let reflected = fn(kind) {
    case pen.reflect {
      Some(#(k, c)) if k == kind -> Pt(2.0 *. at.x -. c.x, 2.0 *. at.y -. c.y)
      _ -> at
    }
  }
  let draw = fn(rest, piece, to, reflect) {
    Ok(#(
      rest,
      command,
      Pen(..pen, at: to, reflect: reflect, pieces: [piece, ..pen.pieces]),
    ))
  }
  case string.uppercase(command) {
    "M" -> {
      use #(nums, rest) <- result.try(take(tokens, 2))
      let assert [x, y] = nums
      let p = point(x, y)
      let next = case relative {
        True -> "l"
        False -> "L"
      }
      Ok(#(
        rest,
        next,
        Pen(..finish(pen, False), at: p, start: p, reflect: None),
      ))
    }
    "L" -> {
      use #(nums, rest) <- result.try(take(tokens, 2))
      let assert [x, y] = nums
      let p = point(x, y)
      draw(rest, Straight(at, p), p, None)
    }
    "H" -> {
      use #(nums, rest) <- result.try(take(tokens, 1))
      let assert [x] = nums
      let p = Pt(point(x, 0.0).x, at.y)
      draw(rest, Straight(at, p), p, None)
    }
    "V" -> {
      use #(nums, rest) <- result.try(take(tokens, 1))
      let assert [y] = nums
      let p = Pt(at.x, point(0.0, y).y)
      draw(rest, Straight(at, p), p, None)
    }
    "C" -> {
      use #(nums, rest) <- result.try(take(tokens, 6))
      let assert [x1, y1, x2, y2, x, y] = nums
      let c2 = point(x2, y2)
      let p = point(x, y)
      draw(rest, Cubic(at, point(x1, y1), c2, p), p, Some(#("C", c2)))
    }
    "S" -> {
      use #(nums, rest) <- result.try(take(tokens, 4))
      let assert [x2, y2, x, y] = nums
      let c2 = point(x2, y2)
      let p = point(x, y)
      draw(rest, Cubic(at, reflected("C"), c2, p), p, Some(#("C", c2)))
    }
    "Q" -> {
      use #(nums, rest) <- result.try(take(tokens, 4))
      let assert [x1, y1, x, y] = nums
      let c = point(x1, y1)
      let p = point(x, y)
      draw(rest, Quadratic(at, c, p), p, Some(#("Q", c)))
    }
    "T" -> {
      use #(nums, rest) <- result.try(take(tokens, 2))
      let assert [x, y] = nums
      let c = reflected("Q")
      let p = point(x, y)
      draw(rest, Quadratic(at, c, p), p, Some(#("Q", c)))
    }
    "A" -> {
      use #(nums, rest) <- result.try(take(tokens, 3))
      use #(large, rest) <- result.try(take_flag(rest))
      use #(sweep, rest) <- result.try(take_flag(rest))
      use #(end, rest) <- result.try(take(rest, 2))
      let assert [rx, ry, angle] = nums
      let assert [x, y] = end
      let p = point(x, y)
      let pieces = arc(at, rx, ry, angle *. pi /. 180.0, large, sweep, p)
      Ok(#(
        rest,
        command,
        Pen(
          ..pen,
          at: p,
          reflect: None,
          pieces: list.append(list.reverse(pieces), pen.pieces),
        ),
      ))
    }
    _ -> Error(Nil)
  }
}

// The first n tokens as numbers, and the tokens after them.
fn take(
  tokens: List(String),
  n: Int,
) -> Result(#(List(Float), List(String)), Nil) {
  let #(first, rest) = list.split(tokens, n)
  use nums <- result.try(list.try_map(first, parse_number))
  case list.length(nums) == n {
    True -> Ok(#(nums, rest))
    False -> Error(Nil)
  }
}

// An arc's flag, a single 0 or 1. Flags may be written with nothing after
// them, as in "a5 5 0 016 6", so a token like "016" holds a flag and more.
fn take_flag(tokens: List(String)) -> Result(#(Bool, List(String)), Nil) {
  case tokens {
    ["0", ..rest] -> Ok(#(False, rest))
    ["1", ..rest] -> Ok(#(True, rest))
    ["0" <> more, ..rest] -> Ok(#(False, [more, ..rest]))
    ["1" <> more, ..rest] -> Ok(#(True, [more, ..rest]))
    _ -> Error(Nil)
  }
}

// An elliptical arc from p0 to p1 as cubic curves, by the SVG specification's
// conversion from endpoints to a center and angles.
fn arc(
  p0: Pt,
  rx: Float,
  ry: Float,
  phi: Float,
  large: Bool,
  sweep: Bool,
  p1: Pt,
) -> List(Piece) {
  let rx = float.absolute_value(rx)
  let ry = float.absolute_value(ry)
  case p0 == p1, rx == 0.0 || ry == 0.0 {
    True, _ -> []
    _, True -> [Straight(p0, p1)]
    False, False -> {
      let cos_phi = cos(phi)
      let sin_phi = sin(phi)
      let dx = { p0.x -. p1.x } /. 2.0
      let dy = { p0.y -. p1.y } /. 2.0
      let x1 = cos_phi *. dx +. sin_phi *. dy
      let y1 = 0.0 -. sin_phi *. dx +. cos_phi *. dy
      let grow = x1 *. x1 /. { rx *. rx } +. y1 *. y1 /. { ry *. ry }
      let #(rx, ry) = case grow >. 1.0 {
        True -> #(rx *. sqrt(grow), ry *. sqrt(grow))
        False -> #(rx, ry)
      }
      let num =
        rx *. rx *. ry *. ry -. rx *. rx *. y1 *. y1 -. ry *. ry *. x1 *. x1
      let den = rx *. rx *. y1 *. y1 +. ry *. ry *. x1 *. x1
      let sign = case large == sweep {
        True -> -1.0
        False -> 1.0
      }
      let coef = sign *. sqrt(float.max(0.0, num /. den))
      let cx1 = coef *. rx *. y1 /. ry
      let cy1 = 0.0 -. coef *. ry *. x1 /. rx
      let center =
        Pt(
          cos_phi *. cx1 -. sin_phi *. cy1 +. { p0.x +. p1.x } /. 2.0,
          sin_phi *. cx1 +. cos_phi *. cy1 +. { p0.y +. p1.y } /. 2.0,
        )
      let ux = { x1 -. cx1 } /. rx
      let uy = { y1 -. cy1 } /. ry
      let vx = { 0.0 -. x1 -. cx1 } /. rx
      let vy = { 0.0 -. y1 -. cy1 } /. ry
      let start = atan2(uy, ux)
      let delta = atan2(ux *. vy -. uy *. vx, ux *. vx +. uy *. vy)
      let delta = case sweep, delta {
        False, d if d >. 0.0 -> d -. 2.0 *. pi
        True, d if d <. 0.0 -> d +. 2.0 *. pi
        _, d -> d
      }
      arc_cubics(center, rx, ry, phi, start, delta)
    }
  }
}

// ── Fitting to the canvas ─────────────────────────────────────────────────────

fn fit(
  items: List(Item),
  frame: Option(#(Float, Float, Float, Float)),
) -> Result(List(Segment), String) {
  let #(x, y, w, h) = case frame {
    Some(frame) -> frame
    None -> {
      let samples =
        list.flat_map(items, fn(item) {
          list.flat_map(item.subpaths, fn(sub) {
            list.flat_map(sub.pieces, points(_, 16))
          })
        })
      let #(min_x, max_x) = bounds(list.map(samples, fn(p) { p.x }))
      let #(min_y, max_y) = bounds(list.map(samples, fn(p) { p.y }))
      #(min_x, min_y, max_x -. min_x, max_y -. min_y)
    }
  }
  let size = float.max(w, h)
  case size >. 0.0 {
    False -> Error("its outlines have no size (every point is the same)")
    True -> {
      let scale = fit_size /. size
      let place = fn(p: Pt) {
        Pt(
          500.0 +. { p.x -. x -. w /. 2.0 } *. scale,
          500.0 +. { p.y -. y -. h /. 2.0 } *. scale,
        )
      }
      let place_clip = fn(clip: Clip) {
        Clip(list.map(clip.subpaths, map_subpath(_, place)), clip.even_odd)
      }
      let placed =
        list.map(items, fn(item) {
          Item(
            ..item,
            subpaths: list.map(item.subpaths, map_subpath(_, place)),
            width: item.width *. scale,
            clips: list.map(item.clips, place_clip),
          )
        })
      let frame_clip = case frame {
        Some(_) -> {
          let a = place(Pt(x, y))
          let b = place(Pt(x +. w, y +. h))
          [
            region([[a, Pt(b.x, a.y), b, Pt(a.x, b.y), a]], False),
          ]
        }
        None -> []
      }
      fit_detail(placed, frame_clip, [10.0, 20.0, 40.0, 80.0])
    }
  }
}

fn bounds(values: List(Float)) -> #(Float, Float) {
  case values {
    [] -> #(0.0, 0.0)
    [first, ..rest] ->
      list.fold(rest, #(first, first), fn(acc, v) {
        #(float.min(acc.0, v), float.max(acc.1, v))
      })
  }
}

// Approximate curves with lines about step canvas units long, trying each step
// in turn until the image fits in max_segments.
fn fit_detail(
  items: List(Item),
  frame_clip: List(Region),
  steps: List(Float),
) -> Result(List(Segment), String) {
  case steps {
    [] ->
      Error(
        "it is too detailed to draw (more than "
        <> int.to_string(max_segments)
        <> " lines)",
      )
    [step, ..rest] -> {
      let flats = list.map(items, flatten_item(_, step, frame_clip))
      let segs = visible_segments(flats, []) |> drop_repeats
      case segs, list.length(segs) > max_segments {
        [], _ ->
          Error("its outlines have no size on the canvas, or are all hidden")
        _, True -> fit_detail(items, frame_clip, rest)
        _, False -> Ok(segs)
      }
    }
  }
}

fn flatten_item(item: Item, step: Float, frame_clip: List(Region)) -> Flat {
  let lines =
    list.map(item.subpaths, fn(sub) { #(flatten(sub, step), sub.closed) })
  let fill_polys =
    list.filter_map(lines, fn(line) {
      case line.0 {
        [first, _, _, ..] -> Ok(close_ring(line.0, first))
        _ -> Error(Nil)
      }
    })
  let fill_region = case item.fill, fill_polys {
    True, [_, ..] -> [region(fill_polys, item.even_odd)]
    _, _ -> []
  }
  let clip_polys =
    list.map(item.clips, fn(clip) {
      #(
        list.filter_map(clip.subpaths, fn(sub) {
          case flatten(sub, step) {
            [first, _, _, ..] as points -> Ok(close_ring(points, first))
            _ -> Error(Nil)
          }
        }),
        clip.even_odd,
      )
    })
  let clip_outlines = list.flat_map(clip_polys, fn(clip) { clip.0 })
  let clips =
    list.append(
      frame_clip,
      list.map(clip_polys, fn(clip) { region(clip.0, clip.1) }),
    )
  case item.stroke && item.width >=. wide_stroke {
    True -> {
      let bands =
        list.map(lines, fn(line) { band(line.0, item.width /. 2.0, line.1) })
      let band_regions =
        list.filter_map(bands, fn(rings) {
          case rings {
            [] -> Error(Nil)
            [_] -> Ok(region(rings, False))
            _ -> Ok(region(rings, True))
          }
        })
      Flat(
        list.flatten(bands),
        clip_outlines,
        clips,
        band_regions,
        list.append(fill_region, band_regions),
      )
    }
    False -> {
      let outlines = case item.fill {
        True ->
          list.map(lines, fn(line) {
            case line.0 {
              [first, ..] -> close_ring(line.0, first)
              [] -> []
            }
          })
        False -> list.map(lines, fn(line) { line.0 })
      }
      Flat(outlines, clip_outlines, clips, fill_region, fill_region)
    }
  }
}

fn close_ring(points: List(Pt), first: Pt) -> List(Pt) {
  case list.last(points) {
    Ok(last) if last == first -> points
    _ -> list.append(points, [first])
  }
}

// The points along a subpath, from its start to its end.
fn flatten(subpath: Subpath, step: Float) -> List(Pt) {
  case subpath.pieces {
    [] -> []
    [first, ..] -> [
      start_of(first),
      ..list.flat_map(subpath.pieces, fn(piece) {
        list.drop(points(piece, divisions(piece, step)), 1)
      })
    ]
  }
}

fn start_of(piece: Piece) -> Pt {
  case piece {
    Straight(a, _) -> a
    Quadratic(a, _, _) -> a
    Cubic(a, _, _, _) -> a
  }
}

fn divisions(piece: Piece, step: Float) -> Int {
  let length = case piece {
    Straight(..) -> 0.0
    Quadratic(a, b, c) -> distance(a, b) +. distance(b, c)
    Cubic(a, b, c, d) -> distance(a, b) +. distance(b, c) +. distance(c, d)
  }
  case piece {
    Straight(..) -> 1
    _ -> int.clamp(float.truncate(float.ceiling(length /. step)), 2, 32)
  }
}

// n + 1 points along the piece, from its start to its end.
fn points(piece: Piece, n: Int) -> List(Pt) {
  case piece {
    Straight(a, b) -> [a, b]
    Quadratic(a, b, c) ->
      list.map(range(0, n), fn(i) {
        let t = int.to_float(i) /. int.to_float(n)
        let u = 1.0 -. t
        Pt(
          u *. u *. a.x +. 2.0 *. u *. t *. b.x +. t *. t *. c.x,
          u *. u *. a.y +. 2.0 *. u *. t *. b.y +. t *. t *. c.y,
        )
      })
    Cubic(a, b, c, d) ->
      list.map(range(0, n), fn(i) {
        let t = int.to_float(i) /. int.to_float(n)
        let u = 1.0 -. t
        let wa = u *. u *. u
        let wb = 3.0 *. u *. u *. t
        let wc = 3.0 *. u *. t *. t
        let wd = t *. t *. t
        Pt(
          wa *. a.x +. wb *. b.x +. wc *. c.x +. wd *. d.x,
          wa *. a.y +. wb *. b.y +. wc *. c.y +. wd *. d.y,
        )
      })
  }
}

// The outline of the band a stroke half_width to each side of the points
// paints, with mitered corners and flat ends: one ring around an open line,
// or the rings to either side of a closed one.
fn band(points: List(Pt), half_width: Float, closed: Bool) -> List(List(Pt)) {
  let points = dedupe(points)
  let points = case closed, list.first(points), list.last(points) {
    True, Ok(first), Ok(last) if first == last ->
      list.take(points, list.length(points) - 1)
    _, _, _ -> points
  }
  case points, closed {
    [_, _, _, ..], True -> {
      let ring = list.append(points, list.take(points, 1))
      let normals = list.map(list.window_by_2(ring), normal)
      let previous = case list.last(normals) {
        Ok(last) -> [last, ..list.take(normals, list.length(normals) - 1)]
        Error(_) -> []
      }
      let offsets = list.map2(previous, normals, join)
      let side = fn(sign) {
        let side =
          list.map2(points, offsets, fn(p, o) {
            shift(p, o, sign *. half_width)
          })
        close_ring(side, shift_first(points, offsets, sign *. half_width))
      }
      [side(1.0), side(-1.0)]
    }
    [_, _, ..], _ -> {
      let normals = list.map(list.window_by_2(points), normal)
      let assert [first_normal, ..] = normals
      let assert Ok(last_normal) = list.last(normals)
      let offsets =
        list.map2(
          [first_normal, ..normals],
          list.append(normals, [last_normal]),
          join,
        )
      let left =
        list.map2(points, offsets, fn(p, o) { shift(p, o, half_width) })
      let right =
        list.map2(points, offsets, fn(p, o) { shift(p, o, 0.0 -. half_width) })
      case left {
        [first, ..] -> [list.flatten([left, list.reverse(right), [first]])]
        [] -> []
      }
    }
    _, _ -> []
  }
}

fn shift_first(points: List(Pt), offsets: List(Pt), d: Float) -> Pt {
  case points, offsets {
    [p, ..], [o, ..] -> shift(p, o, d)
    _, _ -> Pt(0.0, 0.0)
  }
}

fn dedupe(points: List(Pt)) -> List(Pt) {
  list.fold(points, [], fn(acc, p) {
    case acc {
      [last, ..] if last == p -> acc
      _ -> [p, ..acc]
    }
  })
  |> list.reverse
}

fn shift(p: Pt, direction: Pt, d: Float) -> Pt {
  Pt(p.x +. direction.x *. d, p.y +. direction.y *. d)
}

// The unit normal to the left of the line from a to b.
fn normal(pair: #(Pt, Pt)) -> Pt {
  let #(a, b) = pair
  let len = distance(a, b)
  case len >. 0.0 {
    True -> Pt({ a.y -. b.y } /. len, { b.x -. a.x } /. len)
    False -> Pt(0.0, 0.0)
  }
}

// The offset at a corner between lines with normals n1 and n2: the miter,
// limited to four times the half width.
fn join(n1: Pt, n2: Pt) -> Pt {
  let m = Pt(n1.x +. n2.x, n1.y +. n2.y)
  let len = sqrt(m.x *. m.x +. m.y *. m.y)
  case len <. 0.000001 {
    True -> n1
    False -> {
      let unit = Pt(m.x /. len, m.y /. len)
      let k = 1.0 /. float.max(unit.x *. n1.x +. unit.y *. n1.y, 0.25)
      Pt(unit.x *. k, unit.y *. k)
    }
  }
}

fn distance(a: Pt, b: Pt) -> Float {
  sqrt({ b.x -. a.x } *. { b.x -. a.x } +. { b.y -. a.y } *. { b.y -. a.y })
}

fn sqrt(x: Float) -> Float {
  float.square_root(x) |> result.unwrap(0.0)
}

// ── Clipping and hiding ───────────────────────────────────────────────────────

fn region(polygons: List(List(Pt)), even_odd: Bool) -> Region {
  let edges = list.flat_map(polygons, list.window_by_2)
  let all = list.flatten(polygons)
  let #(min_x, max_x) = bounds(list.map(all, fn(p) { p.x }))
  let #(min_y, max_y) = bounds(list.map(all, fn(p) { p.y }))
  Region(edges, even_odd, Box(min_x, min_y, max_x, max_y))
}

// The segments of each item that are inside its clips and not hidden by its
// own inside or by any item painted after it, in paint order.
fn visible_segments(flats: List(Flat), acc: List(Segment)) -> List(Segment) {
  case flats {
    [] -> list.reverse(acc)
    [flat, ..later] -> {
      let occluders = [
        #(flat.self_cover, flat.clips),
        ..list.filter_map(later, fn(other) {
          case other.cover {
            [] -> Error(Nil)
            cover -> Ok(#(cover, other.clips))
          }
        })
      ]
      let cut = fn(lines, regions, wanted) {
        list.flat_map(lines, list.window_by_2)
        |> list.filter(fn(pair) { pair.0 != pair.1 })
        |> list.flat_map(fn(pair) {
          keep(pair.0, pair.1, regions, fn(mid, _) { wanted(mid) })
        })
      }
      let segs =
        list.append(
          cut(flat.outlines, flat.clips, inside_all(flat.clips, _)),
          cut(flat.clip_outlines, list.append(flat.clips, flat.cover), fn(mid) {
            inside_all(flat.clips, mid)
            && list.any(flat.cover, contains(_, mid))
          }),
        )
        |> list.flat_map(fn(pair) { unhidden(pair, occluders) })
        |> list.filter_map(fn(pair) {
          let #(a, b) = pair
          let s =
            Segment(
              float.round(a.x),
              float.round(a.y),
              float.round(b.x),
              float.round(b.y),
            )
          case s.x1 == s.x2 && s.y1 == s.y2 {
            True -> Error(Nil)
            False -> Ok(s)
          }
        })
      visible_segments(later, list.append(list.reverse(segs), acc))
    }
  }
}

// The segments without any that repeat an earlier one, in either direction.
fn drop_repeats(segments: List(Segment)) -> List(Segment) {
  let #(_, kept) =
    list.fold(segments, #(set.new(), []), fn(acc, s) {
      let #(seen, kept) = acc
      let key = case s.x1 < s.x2 || { s.x1 == s.x2 && s.y1 <= s.y2 } {
        True -> #(s.x1, s.y1, s.x2, s.y2)
        False -> #(s.x2, s.y2, s.x1, s.y1)
      }
      case set.contains(seen, key) {
        True -> acc
        False -> #(set.insert(seen, key), [s, ..kept])
      }
    })
  list.reverse(kept)
}

// The parts of a line no occluder hides. An occluder hides what is inside its
// cover and its clips on both sides of the line, so lines along its edge stay.
fn unhidden(
  pair: #(Pt, Pt),
  occluders: List(#(List(Region), List(Region))),
) -> List(#(Pt, Pt)) {
  list.fold(occluders, [pair], fn(pieces, occluder) {
    let #(cover, clips) = occluder
    list.flat_map(pieces, fn(piece) {
      let #(a, b) = piece
      case list.any(cover, fn(r) { overlaps(r.box, a, b) }) {
        False -> [piece]
        True ->
          keep(a, b, list.append(cover, clips), fn(mid, n) {
            let hidden = fn(p) {
              list.any(cover, contains(_, p)) && list.all(clips, contains(_, p))
            }
            !{
              hidden(shift(mid, n, tolerance))
              && hidden(shift(mid, n, 0.0 -. tolerance))
            }
          })
      }
    })
  })
}

// The parts of the line from a to b, split wherever it crosses an edge of the
// regions, for which wanted(midpoint, unit normal) holds, joined back up
// where neighbouring parts are both kept.
fn keep(
  a: Pt,
  b: Pt,
  regions: List(Region),
  wanted: fn(Pt, Pt) -> Bool,
) -> List(#(Pt, Pt)) {
  let n = normal(#(a, b))
  let at = fn(t) { Pt(a.x +. { b.x -. a.x } *. t, a.y +. { b.y -. a.y } *. t) }
  let cuts =
    list.flat_map(regions, fn(r) {
      case overlaps(r.box, a, b) {
        False -> []
        True ->
          list.filter_map(r.edges, fn(edge) { crossing(a, b, edge.0, edge.1) })
      }
    })
  let ts = list.sort([0.0, 1.0, ..cuts], float.compare)
  list.window_by_2(ts)
  |> list.filter(fn(pair) { pair.1 -. pair.0 >. 0.000001 })
  |> list.filter(fn(pair) { wanted(at({ pair.0 +. pair.1 } /. 2.0), n) })
  |> list.fold([], fn(acc, pair) {
    case acc {
      [#(t0, t1), ..rest] if t1 == pair.0 -> [#(t0, pair.1), ..rest]
      _ -> [pair, ..acc]
    }
  })
  |> list.reverse
  |> list.map(fn(pair) { #(at(pair.0), at(pair.1)) })
}

// Where along a..b (from 0 to 1) it crosses c..d, if it does.
fn crossing(a: Pt, b: Pt, c: Pt, d: Pt) -> Result(Float, Nil) {
  let rx = b.x -. a.x
  let ry = b.y -. a.y
  let sx = d.x -. c.x
  let sy = d.y -. c.y
  let den = rx *. sy -. ry *. sx
  case float.absolute_value(den) <. 0.000000001 {
    True -> Error(Nil)
    False -> {
      let t = { { c.x -. a.x } *. sy -. { c.y -. a.y } *. sx } /. den
      let u = { { c.x -. a.x } *. ry -. { c.y -. a.y } *. rx } /. den
      case t >. 0.0 && t <. 1.0 && u >=. 0.0 && u <=. 1.0 {
        True -> Ok(t)
        False -> Error(Nil)
      }
    }
  }
}

fn overlaps(box: Box, a: Pt, b: Pt) -> Bool {
  float.max(a.x, b.x) >=. box.min_x -. tolerance
  && float.min(a.x, b.x) <=. box.max_x +. tolerance
  && float.max(a.y, b.y) >=. box.min_y -. tolerance
  && float.min(a.y, b.y) <=. box.max_y +. tolerance
}

// Whether p is inside every region, counting points on an edge as inside.
fn inside_all(regions: List(Region), p: Pt) -> Bool {
  list.all(regions, fn(r) { contains(r, p) || near_edge(r, p) })
}

fn contains(r: Region, p: Pt) -> Bool {
  case
    p.x <. r.box.min_x
    || p.x >. r.box.max_x
    || p.y <. r.box.min_y
    || p.y >. r.box.max_y
  {
    True -> False
    False -> {
      let winding =
        list.fold(r.edges, 0, fn(w, edge) {
          let #(a, b) = edge
          let side =
            { b.x -. a.x } *. { p.y -. a.y } -. { p.x -. a.x } *. { b.y -. a.y }
          case a.y <=. p.y, b.y >. p.y, b.y <=. p.y, a.y >. p.y {
            True, True, _, _ if side >. 0.0 -> w + 1
            _, _, True, True if side <. 0.0 -> w - 1
            _, _, _, _ -> w
          }
        })
      case r.even_odd {
        True -> winding % 2 != 0
        False -> winding != 0
      }
    }
  }
}

fn near_edge(r: Region, p: Pt) -> Bool {
  list.any(r.edges, fn(edge) {
    point_to_segment(p, edge.0, edge.1) <=. tolerance
  })
}

fn point_to_segment(p: Pt, a: Pt, b: Pt) -> Float {
  let dx = b.x -. a.x
  let dy = b.y -. a.y
  let len2 = dx *. dx +. dy *. dy
  case len2 >. 0.0 {
    False -> distance(p, a)
    True -> {
      let t =
        float.clamp(
          { { p.x -. a.x } *. dx +. { p.y -. a.y } *. dy } /. len2,
          0.0,
          1.0,
        )
      distance(p, Pt(a.x +. t *. dx, a.y +. t *. dy))
    }
  }
}
