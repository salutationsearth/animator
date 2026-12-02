//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import examples
import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}
import svg_upload

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = ""

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

/// localStorage key for the whole drawing library (names, sources, current).
const storage_key = "animator-library"

/// Sentinel <option> value that opens the new-drawing name prompt.
const new_drawing_value = "__new__"

const new_drawing_source = "fn draw(shape_slider: Int) -> List(Path) {\n  [Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2)]\n}\n"

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    // Error notice text; empty when the latest run succeeded.
    output: String,
    // Value passed to draw as shape_slider, in [0, 100].
    shape_slider: Int,
    // Animation rate: 1.0 is normal, 0.0 pauses, negative plays backward.
    speed: Float,
    // Name of the drawing currently open.
    current: String,
    // Named drawings: #(name, source).
    drawings: List(#(String, String)),
    // Bumped to force a view refresh (e.g. after cancelling "New drawing…").
    menu_nonce: Int,
  )
}

pub type Msg {
  SetCode(String)
  SetShapeSlider(Int)
  SetSpeed(Float)
  SelectDrawing(String)

  // Layout controls
  ToggleCode

  // Upload SVG: open the file picker, then draw the chosen file.
  UploadSvg
  SvgChosen(name: String, contents: Result(String, String))
}

// ── Library persistence ────────────────────────────────────────────────────────

fn default_library() -> #(String, List(#(String, String))) {
  let drawings = examples.all
  case drawings {
    [#(name, _), ..] -> #(name, drawings)
    [] -> #("drawing", [#("drawing", new_drawing_source)])
  }
}

fn encode_library(current: String, drawings: List(#(String, String))) -> String {
  json.object([
    #("current", json.string(current)),
    #(
      "drawings",
      json.array(drawings, fn(pair) {
        let #(name, source) = pair
        json.object([
          #("name", json.string(name)),
          #("source", json.string(source)),
        ])
      }),
    ),
  ])
  |> json.to_string
}

fn decode_library(
  raw: String,
) -> Result(#(String, List(#(String, String))), Nil) {
  let drawing_decoder = {
    use name <- decode.field("name", decode.string)
    use source <- decode.field("source", decode.string)
    decode.success(#(name, source))
  }
  let library_decoder = {
    use current <- decode.field("current", decode.string)
    use drawings <- decode.field("drawings", decode.list(drawing_decoder))
    decode.success(#(current, drawings))
  }
  case json.parse(raw, library_decoder) {
    Ok(#(current, drawings)) ->
      case drawings {
        [] -> Error(Nil)
        _ ->
          // Fall back to the first drawing if `current` is missing from the list.
          case list.key_find(drawings, current) {
            Ok(_) -> Ok(#(current, drawings))
            Error(_) -> {
              let assert [#(name, _), ..] = drawings
              Ok(#(name, drawings))
            }
          }
      }
    Error(_) -> Error(Nil)
  }
}

fn load_library() -> #(String, List(#(String, String))) {
  case data.storage_get(storage_key) {
    Ok(raw) ->
      case decode_library(raw) {
        Ok(lib) -> lib
        Error(_) -> default_library()
      }
    Error(_) -> default_library()
  }
}

fn save_library(current: String, drawings: List(#(String, String))) -> Nil {
  data.storage_set(storage_key, encode_library(current, drawings))
}

fn persist(model: Model) -> Effect(Msg) {
  effect.from(fn(_) { save_library(model.current, model.drawings) })
}

fn set_current_source(
  drawings: List(#(String, String)),
  current: String,
  source: String,
) -> List(#(String, String)) {
  list.map(drawings, fn(pair) {
    let #(name, _) = pair
    case name == current {
      True -> #(name, source)
      False -> pair
    }
  })
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let #(current, drawings) = load_library()
  let source = case list.key_find(drawings, current) {
    Ok(src) -> src
    Error(_) -> new_drawing_source
  }
  let model =
    Model(
      source: source,
      code_open: True,
      output: "",
      shape_slider: 10,
      speed: 1.0,
      current: current,
      drawings: drawings,
      menu_nonce: 0,
    )
  #(
    model,
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
      persist(model),
    ]),
  )
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

fn clear_canvas() -> Effect(Msg) {
  effect.from(fn(_) {
    render.set_drawing([])
    render.reset_clock()
  })
}

fn apply_source(model: Model, source: String, reset: Bool) -> #(Model, Effect(Msg)) {
  let drawings = set_current_source(model.drawings, model.current, source)
  let model = Model(..model, source: source, drawings: drawings)
  let reset_fx = case reset {
    True -> effect.from(fn(_) { render.reset_clock() })
    False -> effect.none()
  }
  case run_source(model.shape_slider, source) {
    Ok(paths) -> #(
      Model(..model, output: ""),
      effect.batch([reset_fx, draw_paths(paths), persist(model)]),
    )
    Error(err) -> #(
      Model(..model, output: err),
      effect.batch([clear_canvas(), persist(model)]),
    )
  }
}

fn open_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  case list.key_find(model.drawings, name) {
    Error(_) -> #(model, effect.none())
    Ok(source) -> {
      let model = Model(..model, current: name, source: source)
      let #(model, run_fx) = apply_source(model, source, True)
      #(
        model,
        effect.batch([
          editor.mount(source, SetCode),
          run_fx,
        ]),
      )
    }
  }
}

fn create_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  case list.key_find(model.drawings, name) {
    // Name already used: just open that drawing.
    Ok(_) -> open_drawing(model, name)
    Error(_) -> {
      let drawings = list.append(model.drawings, [#(name, new_drawing_source)])
      let model =
        Model(
          ..model,
          current: name,
          drawings: drawings,
          source: new_drawing_source,
        )
      let #(model, run_fx) = apply_source(model, new_drawing_source, True)
      #(
        model,
        effect.batch([
          editor.mount(new_drawing_source, SetCode),
          run_fx,
        ]),
      )
    }
  }
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, evaluate user code and report errors.
    SetCode(text) -> apply_source(model, text, True)

    // Dragging the shape slider re-runs draw but keeps the clock, so a finished
    // drawing updates in place rather than restarting.
    SetShapeSlider(value) -> {
      let model = Model(..model, shape_slider: value)
      case run_source(value, model.source) {
        Ok(paths) -> #(
          Model(..model, output: ""),
          draw_paths(paths),
        )
        Error(err) -> #(
          Model(..model, output: err),
          clear_canvas(),
        )
      }
    }

    SetSpeed(rate) -> #(
      Model(..model, speed: rate),
      effect.from(fn(_) { render.set_speed(rate) }),
    )

    SelectDrawing(value) ->
      case value == new_drawing_value {
        True ->
          case data.prompt_drawing_name() {
            // Cancelled: bump menu_nonce so the <select> re-renders on the
            // current drawing instead of staying on "New drawing…".
            "" -> #(
              Model(..model, menu_nonce: model.menu_nonce + 1),
              effect.none(),
            )
            name -> create_drawing(model, name)
          }
        False -> open_drawing(model, value)
      }

    UploadSvg -> #(model, svg_upload.pick(SvgChosen))

    // A bad file leaves the editor untouched; a good one becomes a new
    // drawing, named after the file, that opens and runs right away.
    SvgChosen(name, contents) ->
      case svg_upload.program(name, contents) {
        Error(message) -> #(Model(..model, output: message), effect.none())
        Ok(source) -> {
          let taken = list.map(model.drawings, fn(pair) { pair.0 })
          let name = svg_upload.drawing_name(name, taken)
          let drawings = list.append(model.drawings, [#(name, source)])
          let model =
            Model(..model, current: name, drawings: drawings, source: source)
          let #(model, run_fx) = apply_source(model, source, True)
          #(model, effect.batch([editor.mount(source, SetCode), run_fx]))
        }
      }
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      view_drawing_select(model),
      html.div([attr.class("drawing-bar")], [
        html.button(
          [
            attr.class("icon-btn"),
            attr.attribute("data-test-id", "upload-svg"),
            event.on_click(UploadSvg),
          ],
          [html.text("Upload SVG")],
        ),
      ]),
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_drawing_select(model: Model) -> Element(Msg) {
  let drawing_options =
    list.map(model.drawings, fn(pair) {
      let #(name, _) = pair
      html.option(
        [attr.value(name), attr.selected(name == model.current)],
        name,
      )
    })
  let new_option =
    html.option([attr.value(new_drawing_value)], "New drawing…")
  html.div([attr.class("drawing-bar")], [
    html.label([attr.class("drawing-select-label")], [
      html.span([], [html.text("drawing")]),
      html.select(
        [
          attr.attribute("data-test-id", "drawing-select"),
          attr.class("drawing-select"),
          // Keep the visible selection on the open drawing (also after cancelling
          // "New drawing…", which bumps menu_nonce to force a refresh).
          attr.value(model.current),
          attr.attribute("data-menu-nonce", int.to_string(model.menu_nonce)),
          event.on_change(SelectDrawing),
        ],
        list.append(drawing_options, [new_option]),
      ),
    ]),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.canvas([attr.id("animation-canvas"), attr.class("canvas")]),
    view_controls(model),
    case model.output {
      "" -> element.none()
      _ -> html.pre([attr.class("output")], [html.text(model.output)])
    },
  ])
}

fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("controls")], [
    html.label([attr.class("control")], [
      html.span([], [html.text("shape")]),
      html.input([
        attr.type_("range"),
        attr.min("0"),
        attr.max("100"),
        attr.step("1"),
        attr.value(int.to_string(model.shape_slider)),
        attr.attribute("data-test-id", "shape-slider"),
        event.on_input(on_shape_input),
      ]),
    ]),
    html.label([attr.class("control")], [
      html.span([], [html.text("speed")]),
      html.input([
        attr.type_("range"),
        attr.min("-300"),
        attr.max("300"),
        attr.step("1"),
        attr.value(speed_to_slider(model.speed)),
        attr.attribute("data-test-id", "speed-slider"),
        event.on_input(on_speed_input),
      ]),
    ]),
  ])
}

fn on_shape_input(raw: String) -> Msg {
  case int.parse(raw) {
    Ok(n) -> SetShapeSlider(n)
    Error(_) -> SetShapeSlider(0)
  }
}

fn on_speed_input(raw: String) -> Msg {
  case int.parse(raw) {
    Ok(n) -> SetSpeed(int.to_float(n) /. 100.0)
    Error(_) -> SetSpeed(1.0)
  }
}

fn speed_to_slider(speed: Float) -> String {
  int.to_string(float.round(speed *. 100.0))
}

/// Convert evaluated Paths into RenderPaths and push them to the canvas.
fn draw_paths(paths: List(Path)) -> Effect(Msg) {
  effect.from(fn(_) {
    list.map(paths, fn(path) { render.render_path(path, "#ffffff") })
    |> render.set_drawing
  })
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
