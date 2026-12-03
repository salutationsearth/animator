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
  // 19:10, with a canton over the top seven of the thirteen stripes.
  list.flatten([
    flag(760, 400, 0, 10),
    stripes(-76, -200, 456, 215, 7, False, 10, 25),
    stripes(-380, 15, 760, 185, 6, False, 25, 40),
    rect(-380, -200, 304, 215, 40, 45),
    star_grid(-380, -200, 304, 215, 9, 6, 12, True, 45, 85),
  ])
}
",
  ),
  #(
    "scotland_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 5:3, with a saltire a fifth of the flag's height thick.
  list.flatten([
    flag(750, 450, 0, 10),
    saltire(-375, -225, 750, 450, 90, 10, 30),
  ])
}
",
  ),
  #(
    "sweden_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 16:10, a Nordic cross: 5 + 2 + 9 units across and 4 + 2 + 4 down.
  list.flatten([
    flag(800, 500, 0, 10),
    cross(-400, -250, 800, 500, 100, -100, 10, 30),
  ])
}
",
  ),
  #(
    "france_flag",
    "fn draw(shape_slider: Int) -> List(Path) {
  // 3:2, a tricolor of three equal vertical bands.
  list.flatten([
    flag(750, 500, 0, 10),
    stripes(-375, -250, 750, 500, 3, True, 10, 25),
  ])
}
",
  ),
]
