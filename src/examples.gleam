//// The drawings that a browser with no saved library starts with: each one's
//// name and source.

pub const all = [
  #(
    "fan",
    "fn draw(shape_slider: Int) -> List(Path) {
  fan(30, Point(-200, -200))
}

fn fan(n: Int, start: Point) -> List(Path) {
  case n > 0 {
    True -> [Path(Line(start, Point(n * 10, 200)), 0, 30, 3), ..fan(n - 1, start)]
    False -> []
  }
}
",
  ),
  #(
    "square_spiral",
    "fn draw(shape_slider: Int) -> List(Path) {
  let turns = 20 + shape_slider / 4
  spiral(Point(0, 0), Point(1, 0), 0, turns)
}

fn spiral(p: Point, d: Point, i: Int, n: Int) -> List(Path) {
  case i == n {
    True -> []
    False -> {
      let len = { i / 2 + 1 } * 24
      let q = Point(p.x + d.x * len, p.y + d.y * len)
      [
        Path(Line(p, q), i * 3, i * 3 + 3, 3),
        ..spiral(q, Point(0 - d.y, d.x), i + 1, n)
      ]
    }
  }
}
",
  ),
  #(
    "string_art",
    "fn draw(shape_slider: Int) -> List(Path) {
  let n = 8 + shape_slider / 10
  list.flatten([
    quadrant(1, 1, n, 0),
    quadrant(-1, 1, n, n + 1),
    quadrant(-1, -1, n, { n + 1 } * 2),
    quadrant(1, -1, n, { n + 1 } * 3),
  ])
}

fn quadrant(sx: Int, sy: Int, n: Int, base: Int) -> List(Path) {
  strings(0, sx, sy, n, base)
}

fn strings(i: Int, sx: Int, sy: Int, n: Int, base: Int) -> List(Path) {
  case i > n {
    True -> []
    False -> {
      let a = Point(sx * 420 * i / n, 0)
      let b = Point(0, sy * 420 * { n - i } / n)
      let t = { base + i } * 2
      [Path(Line(a, b), t, t + 8, 2), ..strings(i + 1, sx, sy, n, base)]
    }
  }
}
",
  ),
  #(
    "tree",
    "fn draw(shape_slider: Int) -> List(Path) {
  let depth = 4 + shape_slider / 20
  branch(Point(0, 420), Point(0, -220), 0, depth)
}

fn branch(p: Point, d: Point, level: Int, depth: Int) -> List(Path) {
  case level == depth {
    True -> []
    False -> {
      let q = Point(p.x + d.x, p.y + d.y)
      let left = Point({ d.x - d.y } / 2, { d.y + d.x } / 2)
      let right = Point({ d.x + d.y } / 2, { d.y - d.x } / 2)
      [
        Path(Line(p, q), level * 4, level * 4 + 4, depth - level),
        ..list.append(
          branch(q, left, level + 1, depth),
          branch(q, right, level + 1, depth),
        )
      ]
    }
  }
}
",
  ),
  #(
    "us_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 19:10: thirteen stripes, a canton over the top seven, and fifty stars.
  let old_glory_red = rgb(178, 34, 52)
  let old_glory_blue = rgb(60, 59, 110)
  let corner = Point(-380, -200)
  [
    Path(Flag(760, 400, white), 0, 10, 2),
    Path(Stripes(corner, 760, 400, 13, False, [old_glory_red, white], True), 10, 40, 2),
    Path(Rect(corner, 304, 215, old_glory_blue, True), 40, 50, 2),
    Path(StarGrid(corner, 304, 215, 9, 6, 12, True, white, True), 50, 80, 1),
  ]
}
",
  ),
  #(
    "scotland_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 5:3, a white saltire a fifth of the flag's height thick on blue.
  [
    Path(Flag(750, 450, rgb(0, 94, 184)), 0, 15, 2),
    Path(Saltire(Point(-375, -225), 750, 450, 90, white, True), 15, 35, 2),
  ]
}
",
  ),
  #(
    "sweden_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 16:10, a yellow Nordic cross on blue: 5 + 2 + 9 units across, 4 + 2 + 4 down.
  let corner = Point(-400, -250)
  [
    Path(Flag(800, 500, rgb(0, 106, 167)), 0, 15, 2),
    Path(Cross(corner, 800, 500, Point(-100, 0), 100, rgb(254, 204, 2), True), 15, 35, 2),
  ]
}
",
  ),
  #(
    "france_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 3:2, a tricolor of three equal vertical bands: blue, white, and red.
  let colors = [rgb(0, 38, 84), white, rgb(206, 17, 38)]
  [
    Path(Flag(750, 500, white), 0, 10, 2),
    Path(Stripes(Point(-375, -250), 750, 500, 3, True, colors, True), 10, 30, 2),
  ]
}
",
  ),
]
