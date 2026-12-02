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

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://joseph-maloney.github.io/animator/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = True

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url =
  "https://drive.google.com/file/d/1jhMcdkMZLm18GJhT4VK36wucige8tQRT/view?usp=sharing"

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = True

const default_code =
  "fn draw(shape_slider: Int) -> List(Path) {\n  [Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2)]\n}\n"

const library_key = "animator-drawings"

const open_key = "animator-open-drawing"

@external(javascript, "./escape_fractal.mjs", "source")
fn escape_source(kind: String, detail: Int, zoom: Int, preset: String) -> String

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    output: String,
    shape_slider: Int,
    speed: Float,
    drawings: List(#(String, String)),
    selected: String,
    fractal_kind: String,
    fractal_depth: Int,
    fractal_zoom: Int,
    julia_preset: String,
  )
}

pub type Msg {
  SetCode(String)
  SetShapeSlider(String)
  SetSpeed(String)
  SelectDrawing(String)
  SetFractalKind(String)
  SetFractalDepth(String)
  SetFractalZoom(String)
  SetJuliaPreset(String)
  GenerateFractal

  // Layout controls
  ToggleCode
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let drawings = case data.storage_get(library_key) {
    Ok(saved) ->
      case
        json.parse(
          saved,
          decode.list(
            of: decode.field("name", decode.string, fn(name) {
              decode.field("source", decode.string, fn(source) {
                decode.success(#(name, source))
              })
            }),
          ),
        )
      {
        Ok(items) if items != [] -> items
        _ -> examples.all
      }
    Error(_) -> examples.all
  }
  let selected = case data.storage_get(open_key) {
    Ok(name) ->
      case list.find(drawings, fn(item) { item.0 == name }) {
        Ok(_) -> name
        Error(_) ->
          case list.first(drawings) {
            Ok(item) -> item.0
            Error(_) -> ""
          }
      }
    Error(_) ->
      case list.first(drawings) {
        Ok(item) -> item.0
        Error(_) -> ""
      }
  }
  let source = case list.find(drawings, fn(item) { item.0 == selected }) {
    Ok(item) -> item.1
    Error(_) -> default_code
  }
  let model =
    Model(
      source: source,
      code_open: True,
      output: "",
      shape_slider: 10,
      speed: 1.0,
      drawings: drawings,
      selected: selected,
      fractal_kind: "tree",
      fractal_depth: 4,
      fractal_zoom: 1,
      julia_preset: "spiral",
    )
  #(
    model,
    // Effects that happen automatically at the start go here.
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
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

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    SetCode(text) -> update_drawing(model, text)

    SetShapeSlider(value) -> {
      let slider = int.parse(value) |> result.unwrap(model.shape_slider)
      update_drawing(Model(..model, shape_slider: slider), model.source)
    }

    SetSpeed(value) -> {
      let speed = case float.parse(value) {
        Ok(speed) -> speed
        Error(_) ->
          case int.parse(value) {
            Ok(speed) -> int.to_float(speed)
            Error(_) -> model.speed
          }
      }
      #(
        Model(..model, speed: speed),
        effect.from(fn(_) { render.set_speed(speed) }),
      )
    }

    SetFractalKind(kind) -> #(Model(..model, fractal_kind: kind), effect.none())

    SetFractalDepth(value) -> {
      let depth =
        int.parse(value)
        |> result.unwrap(model.fractal_depth)
        |> int.clamp(1, 4)
      #(Model(..model, fractal_depth: depth), effect.none())
    }

    SetFractalZoom(value) -> {
      let zoom =
        int.parse(value) |> result.unwrap(model.fractal_zoom) |> int.clamp(1, 6)
      #(Model(..model, fractal_zoom: zoom), effect.none())
    }

    SetJuliaPreset(preset) -> #(
      Model(..model, julia_preset: preset),
      effect.none(),
    )

    GenerateFractal -> {
      let source = case is_escape_fractal(model.fractal_kind) {
        True ->
          escape_source(
            model.fractal_kind,
            model.fractal_depth,
            model.fractal_zoom,
            model.julia_preset,
          )
        False -> fractal_source(model.fractal_kind, model.fractal_depth)
      }
      let name =
        fractal_name(model.fractal_kind)
        <> " "
        <> int.to_string(model.fractal_depth)
        <> " · "
        <> int.to_string(list.length(model.drawings) + 1)
      let drawings = [#(name, source), ..model.drawings]
      let next =
        Model(..model, drawings: drawings, selected: name, source: source)
      let #(next, draw_effect) = update_drawing(next, source)
      #(
        next,
        effect.batch([
          editor.mount(source, SetCode),
          effect.from(fn(_) {
            case model.speed >=. 0.0 {
              True -> render.reset_clock()
              False -> Nil
            }
          }),
          draw_effect,
        ]),
      )
    }

    SelectDrawing("") -> {
      let name = data.prompt_drawing_name()
      case name {
        "" -> #(model, effect.none())
        _ -> {
          let next =
            Model(
              ..model,
              drawings: [#(name, default_code), ..model.drawings],
              selected: name,
            )
          persist(next)
          #(
            Model(..next, source: default_code),
            effect.batch([
              editor.mount(default_code, SetCode),
              effect.from(fn(_) { data.storage_set(open_key, name) }),
              effect.from(fn(dispatch) { dispatch(SetCode(default_code)) }),
            ]),
          )
        }
      }
    }

    SelectDrawing(name) -> {
      case list.find(model.drawings, fn(item) { item.0 == name }) {
        Error(_) -> #(model, effect.none())
        Ok(item) -> {
          let next = Model(..model, selected: name, source: item.1)
          #(
            next,
            effect.batch([
              editor.mount(item.1, SetCode),
              effect.from(fn(_) { data.storage_set(open_key, name) }),
              effect.from(fn(dispatch) { dispatch(SetCode(item.1)) }),
            ]),
          )
        }
      }
    }
  }
}

fn update_drawing(model: Model, text: String) -> #(Model, Effect(Msg)) {
  let drawings =
    list.map(model.drawings, fn(item) {
      case item.0 == model.selected {
        True -> #(item.0, text)
        False -> item
      }
    })
  let next = Model(..model, source: text, drawings: drawings)
  persist(next)
  case run_source(model.shape_slider, text) {
    Ok(paths) -> {
      let rendered =
        list.map(paths, fn(path) { render.render_path(path, "#7b2cbf") })
      #(
        Model(..next, output: ""),
        effect.from(fn(_) {
          render.set_drawing(rendered)
          render.set_speed(model.speed)
        }),
      )
    }
    Error(message) -> #(
      Model(..next, output: message),
      effect.from(fn(_) { render.set_drawing([]) }),
    )
  }
}

fn fractal_name(kind: String) -> String {
  case kind {
    "mandelbrot" -> "Mandelbrot set"
    "julia" -> "Julia set"
    "sierpinski" -> "Sierpinski triangle"
    "koch" -> "Koch snowflake"
    _ -> "Branching tree"
  }
}

fn is_escape_fractal(kind: String) -> Bool {
  kind == "mandelbrot" || kind == "julia"
}

fn fractal_source(kind: String, depth: Int) -> String {
  let depth_text = int.to_string(depth)
  case kind {
    "sierpinski" ->
      "fn draw(shape_slider: Int) -> List(Path) {\n"
      <> "  let size = 300 + shape_slider\n"
      <> "  triangle(Point(0 - size, size * 2 / 3), Point(size, size * 2 / 3), Point(0, 0 - size * 7 / 6), "
      <> depth_text
      <> ")\n}\n\n"
      <> "fn triangle(a: Point, b: Point, c: Point, level: Int) -> List(Path) {\n"
      <> "  case level == 0 {\n"
      <> "    True -> [Path(Line(a, b), 0, 10, 2), Path(Line(b, c), 0, 10, 2), Path(Line(c, a), 0, 10, 2)]\n"
      <> "    False -> {\n"
      <> "      let ab = Point({ a.x + b.x } / 2, { a.y + b.y } / 2)\n"
      <> "      let bc = Point({ b.x + c.x } / 2, { b.y + c.y } / 2)\n"
      <> "      let ca = Point({ c.x + a.x } / 2, { c.y + a.y } / 2)\n"
      <> "      list.append(\n"
      <> "        triangle(a, ab, ca, level - 1),\n"
      <> "        list.append(triangle(ab, b, bc, level - 1), triangle(ca, bc, c, level - 1))\n"
      <> "      )\n"
      <> "    }\n"
      <> "  }\n}\n"
    "koch" ->
      "fn draw(shape_slider: Int) -> List(Path) {\n"
      <> "  let size = 250 + shape_slider\n"
      <> "  let a = Point(0 - size, size * 2 / 3)\n"
      <> "  let b = Point(size, size * 2 / 3)\n"
      <> "  let c = Point(0, 0 - size * 7 / 6)\n"
      <> "  list.append(koch(a, b, "
      <> depth_text
      <> "), list.append(koch(b, c, "
      <> depth_text
      <> "), koch(c, a, "
      <> depth_text
      <> ")))\n}\n\n"
      <> "fn koch(a: Point, b: Point, level: Int) -> List(Path) {\n"
      <> "  case level == 0 {\n"
      <> "    True -> [Path(Line(a, b), 0, 10, 2)]\n"
      <> "    False -> {\n"
      <> "      let dx = { b.x - a.x } / 3\n"
      <> "      let dy = { b.y - a.y } / 3\n"
      <> "      let p = Point(a.x + dx, a.y + dy)\n"
      <> "      let peak = Point(p.x + dx / 2 - dy * 7 / 8, p.y + dx * 7 / 8 + dy / 2)\n"
      <> "      let q = Point(a.x + dx * 2, a.y + dy * 2)\n"
      <> "      list.append(\n"
      <> "        koch(a, p, level - 1),\n"
      <> "        list.append(koch(p, peak, level - 1), list.append(koch(peak, q, level - 1), koch(q, b, level - 1)))\n"
      <> "      )\n"
      <> "    }\n"
      <> "  }\n}\n"
    _ ->
      "fn draw(shape_slider: Int) -> List(Path) {\n"
      <> "  branch(Point(0, 430), Point(0, 0 - 180 - shape_slider), 0, "
      <> depth_text
      <> ")\n}\n\n"
      <> "fn branch(p: Point, d: Point, level: Int, depth: Int) -> List(Path) {\n"
      <> "  case level == depth {\n"
      <> "    True -> []\n"
      <> "    False -> {\n"
      <> "      let q = Point(p.x + d.x, p.y + d.y)\n"
      <> "      let left = Point({ d.x - d.y } / 2, { d.y + d.x } / 2)\n"
      <> "      let right = Point({ d.x + d.y } / 2, { d.y - d.x } / 2)\n"
      <> "      [\n"
      <> "        Path(Line(p, q), level * 4, level * 4 + 4, depth - level),\n"
      <> "        ..list.append(\n"
      <> "          branch(q, left, level + 1, depth),\n"
      <> "          branch(q, right, level + 1, depth)\n"
      <> "        )\n"
      <> "      ]\n"
      <> "    }\n"
      <> "  }\n}\n"
  }
}

fn persist(model: Model) -> Nil {
  let saved =
    model.drawings
    |> json.array(of: fn(item) {
      json.object([
        #("name", json.string(item.0)),
        #("source", json.string(item.1)),
      ])
    })
    |> json.to_string
  data.storage_set(library_key, saved)
  data.storage_set(open_key, model.selected)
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
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.div([attr.class("controls")], [
      html.div([attr.class("fractal-generator")], [
        html.strong([], [html.text("Fractal generator")]),
        html.select(
          [
            attr.attribute("aria-label", "Fractal type"),
            event.on_change(SetFractalKind),
          ],
          [
            html.option(
              [attr.value("tree"), attr.selected(model.fractal_kind == "tree")],
              "Branching tree",
            ),
            html.option(
              [
                attr.value("sierpinski"),
                attr.selected(model.fractal_kind == "sierpinski"),
              ],
              "Sierpiński triangle",
            ),
            html.option(
              [attr.value("koch"), attr.selected(model.fractal_kind == "koch")],
              "Koch snowflake",
            ),
            html.option(
              [
                attr.value("mandelbrot"),
                attr.selected(model.fractal_kind == "mandelbrot"),
              ],
              "Mandelbrot set",
            ),
            html.option(
              [
                attr.value("julia"),
                attr.selected(model.fractal_kind == "julia"),
              ],
              "Julia set",
            ),
          ],
        ),
        html.label([], [
          html.text(case is_escape_fractal(model.fractal_kind) {
            True -> "Detail"
            False -> "Depth"
          }),
          html.input([
            attr.type_("range"),
            attr.min("1"),
            attr.max("4"),
            attr.step("1"),
            attr.value(int.to_string(model.fractal_depth)),
            event.on_input(SetFractalDepth),
          ]),
          html.text(int.to_string(model.fractal_depth)),
        ]),
        case is_escape_fractal(model.fractal_kind) {
          False -> element.none()
          True ->
            html.label([], [
              html.text("Zoom"),
              html.input([
                attr.type_("range"),
                attr.min("1"),
                attr.max("6"),
                attr.step("1"),
                attr.value(int.to_string(model.fractal_zoom)),
                event.on_input(SetFractalZoom),
              ]),
              html.text(int.to_string(model.fractal_zoom) <> "×"),
            ])
        },
        case model.fractal_kind {
          "julia" ->
            html.label([], [
              html.text("Julia constant"),
              html.select([event.on_change(SetJuliaPreset)], [
                html.option(
                  [
                    attr.value("spiral"),
                    attr.selected(model.julia_preset == "spiral"),
                  ],
                  "Spiral (−0.8 + 0.156i)",
                ),
                html.option(
                  [
                    attr.value("basilica"),
                    attr.selected(model.julia_preset == "basilica"),
                  ],
                  "Basilica (−1)",
                ),
                html.option(
                  [
                    attr.value("rabbit"),
                    attr.selected(model.julia_preset == "rabbit"),
                  ],
                  "Rabbit (−0.123 + 0.745i)",
                ),
              ]),
            ])
          _ -> element.none()
        },
        html.button(
          [attr.class("generate-fractal"), event.on_click(GenerateFractal)],
          [html.text("Generate")],
        ),
      ]),
      html.select(
        [
          attr.attribute("data-test-id", "drawing-select"),
          event.on_change(SelectDrawing),
        ],
        [
          html.option([attr.value(""), attr.selected(False)], "New drawing…"),
          ..list.map(model.drawings, fn(item) {
            html.option(
              [attr.value(item.0), attr.selected(item.0 == model.selected)],
              item.0,
            )
          })
        ],
      ),
      html.label([], [
        html.text("Shape"),
        html.input([
          attr.type_("range"),
          attr.min("0"),
          attr.max("100"),
          attr.step("1"),
          attr.value(int.to_string(model.shape_slider)),
          attr.attribute("data-test-id", "shape-slider"),
          event.on_input(SetShapeSlider),
        ]),
      ]),
      html.label([], [
        html.text("Speed"),
        html.input([
          attr.type_("range"),
          attr.min("-2"),
          attr.max("2"),
          attr.step("0.1"),
          attr.value(float.to_string(model.speed)),
          attr.attribute("data-test-id", "speed-slider"),
          event.on_input(SetSpeed),
        ]),
      ]),
    ]),
    html.canvas([
      attr.id("animation-canvas"),
      attr.class("canvas"),
    ]),
    case model.output {
      "" -> element.none()
      message ->
        html.pre([attr.class("output"), attr.attribute("role", "alert")], [
          html.text(message),
        ])
    },
  ])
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
