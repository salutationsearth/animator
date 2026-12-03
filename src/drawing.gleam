//// Drawing a program: call its draw function on the shape slider's value and
//// convert the list it returns into the Paths the animator renders.
////
//// The user's integers become the Float fields the geometry needs.

import errors.{type EvalError, BadDrawing, PathLimit}
import evaluator.{type GlobalFrame, type Value, VBool, VData, VInt, VList}
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import limits
import shape.{
  type Path, type Point, type Shape, Circle, ColorLine, Cross, Flag, Line, Path,
  Point, Polygon, Rect, Saltire, Star, StarGrid, Stripes, Triangle,
}

/// Call the program's draw function on shape_slider, returning its list of
/// paths or the evaluation error, so the app can show failures.
pub fn try_draw(
  shape_slider: Int,
  global: GlobalFrame,
) -> Result(List(Path), EvalError) {
  case evaluator.run("draw", [VInt(shape_slider)], global) {
    Ok(VList(items)) ->
      // The step allowance bounds what evaluation can build, but the
      // renderer redraws every path each frame, so a finished drawing is
      // also capped.
      case list.length(items) > limits.path_limit {
        True -> Error(PathLimit)
        False -> list.try_map(items, to_path)
      }
    Ok(_) -> Error(BadDrawing("return value of draw is not a list"))
    Error(err) -> Error(err)
  }
}

fn to_path(v: Value) -> Result(Path, EvalError) {
  case v {
    VData("Path", [shape, VInt(start), VInt(end), VInt(thickness)]) -> {
      use s <- result.try(to_shape(shape))
      Ok(Path(
        s,
        int.to_float(start),
        int.to_float(end),
        int.to_float(thickness),
      ))
    }
    _ -> Error(BadDrawing("some element is not a well-formed path"))
  }
}

fn to_shape(v: Value) -> Result(Shape, EvalError) {
  case v {
    VData("Line", [start, end]) -> {
      use a <- result.try(to_point(start))
      use b <- result.try(to_point(end))
      Ok(Line(a, b))
    }
    VData(tag, fields) -> flag_shape(tag, fields)
    _ -> Error(BadDrawing("a Path's shape must be a recognized shape"))
  }
}

// A Flag Maker shape (see shape.gleam) from its constructor's fields, whose
// Ints become Floats where the shape measures a size.
fn flag_shape(tag: String, fields: List(Value)) -> Result(Shape, EvalError) {
  let f = int.to_float
  case tag, fields {
    "ColorLine", [a, b, VInt(color)] -> {
      use a <- result.try(to_point(a))
      use b <- result.try(to_point(b))
      Ok(ColorLine(a, b, color))
    }
    "Flag", [VInt(w), VInt(h), VInt(color)] -> Ok(Flag(f(w), f(h), color))
    "Rect", [corner, VInt(w), VInt(h), VInt(color), VBool(filled)] -> {
      use corner <- result.try(to_point(corner))
      Ok(Rect(corner, f(w), f(h), color, filled))
    }
    "Stripes",
      [
        corner,
        VInt(w),
        VInt(h),
        VInt(count),
        VBool(vertical),
        VList(colors),
        VBool(filled),
      ]
    -> {
      use corner <- result.try(to_point(corner))
      use colors <- result.try(list.try_map(colors, to_color))
      Ok(Stripes(corner, f(w), f(h), count, vertical, colors, filled))
    }
    "Star", [center, VInt(r), VInt(points), VInt(color), VBool(filled)] -> {
      use center <- result.try(to_point(center))
      Ok(Star(center, f(r), points, color, filled))
    }
    "StarGrid",
      [
        corner,
        VInt(w),
        VInt(h),
        VInt(rows),
        VInt(columns),
        VInt(r),
        VBool(staggered),
        VInt(color),
        VBool(filled),
      ]
    -> {
      use corner <- result.try(to_point(corner))
      Ok(StarGrid(
        corner,
        f(w),
        f(h),
        rows,
        columns,
        f(r),
        staggered,
        color,
        filled,
      ))
    }
    "Cross",
      [corner, VInt(w), VInt(h), center, VInt(t), VInt(color), VBool(filled)]
    -> {
      use corner <- result.try(to_point(corner))
      use center <- result.try(to_point(center))
      Ok(Cross(corner, f(w), f(h), center, f(t), color, filled))
    }
    "Saltire", [corner, VInt(w), VInt(h), VInt(t), VInt(color), VBool(filled)]
    -> {
      use corner <- result.try(to_point(corner))
      Ok(Saltire(corner, f(w), f(h), f(t), color, filled))
    }
    "Circle", [center, VInt(r), VInt(color), VBool(filled)] -> {
      use center <- result.try(to_point(center))
      Ok(Circle(center, f(r), color, filled))
    }
    "Triangle", [a, b, c, VInt(color), VBool(filled)] -> {
      use a <- result.try(to_point(a))
      use b <- result.try(to_point(b))
      use c <- result.try(to_point(c))
      Ok(Triangle(a, b, c, color, filled))
    }
    "Polygon", [VList(points), VInt(color), VBool(filled)] -> {
      use points <- result.try(list.try_map(points, to_point))
      Ok(Polygon(points, color, filled))
    }
    _, _ ->
      case list.key_find(evaluator.constructors, tag) {
        Ok(names) if tag != "Point" && tag != "Path" ->
          Error(BadDrawing(
            "a "
            <> tag
            <> " needs the right kind of value for each of "
            <> string.join(names, ", "),
          ))
        _ -> Error(BadDrawing("a Path's shape must be a recognized shape"))
      }
  }
}

fn to_color(v: Value) -> Result(Int, EvalError) {
  case v {
    VInt(color) -> Ok(color)
    _ -> Error(BadDrawing("a color must be an Int"))
  }
}

fn to_point(v: Value) -> Result(Point, EvalError) {
  case v {
    VData("Point", [VInt(x), VInt(y)]) ->
      Ok(Point(int.to_float(x), int.to_float(y)))
    _ -> Error(BadDrawing("expected a Point"))
  }
}
