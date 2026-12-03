//// The drawing Path types produced by the evaluator and rendered by the
//// animator.
////
//// The canvas maps a 1000-wide box centred on the origin onto its full size, and
//// x, y, and thickness are all in those units.

/// A point in world coordinates.
pub type Point {
  Point(x: Float, y: Float)
}

pub type Shape {
  Line(start: Point, end: Point)
  // The Flag Maker shapes. A color is an RGB Int such as 0xFF0000 (red). A
  // filled shape is painted in its color by rows that sweep down it while its
  // outline is drawn on top; one that isn't filled is drawn as its outline only.
  // Sizes are in world units, like x and y.
  ColorLine(start: Point, end: Point, color: Int)
  // A filled background width wide and height tall, centered on the origin.
  Flag(width: Float, height: Float, color: Int)
  // corner is the top-left corner.
  Rect(corner: Point, width: Float, height: Float, color: Int, filled: Bool)
  // count equal bands, colored in turn from colors.
  Stripes(
    corner: Point,
    width: Float,
    height: Float,
    count: Int,
    vertical: Bool,
    colors: List(Int),
    filled: Bool,
  )
  // A star with points points, the first straight up.
  Star(center: Point, radius: Float, points: Int, color: Int, filled: Bool)
  // rows of five-pointed stars spread evenly over the area. When staggered,
  // every other row has one star fewer, set between the stars around it.
  StarGrid(
    corner: Point,
    width: Float,
    height: Float,
    rows: Int,
    columns: Int,
    radius: Float,
    staggered: Bool,
    color: Int,
    filled: Bool,
  )
  // Bars thickness wide across the area, crossing at center.
  Cross(
    corner: Point,
    width: Float,
    height: Float,
    center: Point,
    thickness: Float,
    color: Int,
    filled: Bool,
  )
  // Diagonal bars thickness wide from corner to corner of the area.
  Saltire(
    corner: Point,
    width: Float,
    height: Float,
    thickness: Float,
    color: Int,
    filled: Bool,
  )
  Circle(center: Point, radius: Float, color: Int, filled: Bool)
  Triangle(a: Point, b: Point, c: Point, color: Int, filled: Bool)
  // The polygon through points, closed back to the first.
  Polygon(points: List(Point), color: Int, filled: Bool)
}

pub type Path {
  // start and end are the times (in tenths of a second) between which the path is
  // drawn: the reveal runs linearly from nothing at start to the complete shape at
  // end. A path with end <= start appears complete the moment it starts.
  Path(shape: Shape, start: Float, end: Float, thickness: Float)
}
