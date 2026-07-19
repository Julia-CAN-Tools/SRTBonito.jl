# ── Styles ────────────────────────────────────────────────────────────────

const DARK_BG       = "#0f0f23"
const SIDEBAR_BG    = "#1a1a2e"
const CARD_BG       = "#16213e"
const ACCENT        = "#0f3460"
const TEXT_PRIMARY   = "#e0e0e0"
const TEXT_SECONDARY = "#a0a0b0"
const GREEN          = "#00c853"
const RED            = "#ff1744"
const AMBER          = "#ffc107"
const BORDER         = "#2a2a4a"

const GLOBAL_CSS = DOM.style("""
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body { font-family: 'Inter', 'Segoe UI', system-ui, sans-serif;
           background: $DARK_BG; color: $TEXT_PRIMARY; }

    .srt-sidebar {
        width: 280px; min-width: 280px; padding: 16px;
        overflow-y: auto; border-right: 1px solid $BORDER;
        height: 100vh; background: $SIDEBAR_BG;
    }
    .srt-sidebar h3 { margin: 0 0 12px 0; font-size: 18px; color: #fff; }
    .srt-sidebar h4 {
        margin: 12px 0 6px 0; font-size: 13px; color: $TEXT_SECONDARY;
        text-transform: uppercase; letter-spacing: 0.5px;
    }
    .srt-sidebar hr {
        border: none; border-top: 1px solid $BORDER; margin: 10px 0;
    }

    .srt-slider-label {
        display: block; font-size: 11px; color: $TEXT_SECONDARY; margin-bottom: 2px;
    }
    .srt-slider-container { margin-bottom: 8px; }

    .srt-btn {
        border: none; padding: 8px 20px; font-size: 14px; font-weight: 600;
        border-radius: 6px; cursor: pointer; color: #fff; margin-right: 6px;
        transition: filter 0.15s;
    }
    .srt-btn:hover { filter: brightness(1.15); }
    .srt-btn-start { background: $GREEN; }
    .srt-btn-stop  { background: $RED; }
    .srt-btn-reset { background: #6c757d; }

    .srt-status {
        text-align: center; font-size: 13px; font-weight: 600;
        padding: 6px; border-radius: 6px; margin-top: 8px;
    }
    .srt-status-idle     { background: #2a2a4a; color: $TEXT_SECONDARY; }
    .srt-status-running  { background: #0a3d20; color: $GREEN; }
    .srt-status-finished { background: #3d3a0a; color: $AMBER; }

    .srt-main { display: flex; height: 100vh; background: $DARK_BG; overflow: hidden; }
    .srt-plot-grid { display: flex; flex: 1; flex-wrap: wrap; height: 100%; overflow: hidden; }
    .srt-plot-cell { width: 50%; height: 50%; padding: 4px; position: relative; }
""")

# ── Widget factories ──────────────────────────────────────────────────────

"""Create a slider widget. Returns (dom_element, Observable{Float64})."""
function make_slider(p::ParamDef)
    r = range(p.min, p.max; step=p.step)
    slider = Bonito.Slider(r; value=p.default)
    label_el = DOM.label(p.label; class="srt-slider-label")
    container = DOM.div(label_el, slider; class="srt-slider-container")
    return container, slider.value
end

"""Create a dropdown widget. Returns (dom_element, Observable{Float64})."""
function make_dropdown(p::ParamDef)
    opts = something(p.options, [("None", 0.0)])
    labels = first.(opts)
    label_to_val = Dict(label => val for (label, val) in opts)

    # Find the default index
    default_idx = findfirst(x -> x[2] == p.default, opts)
    default_idx = something(default_idx, 1)

    dd = Bonito.Dropdown(labels; index=default_idx)

    # Map selected label → Float64 value
    value_obs = Observable(p.default)
    on(dd.value) do selected_label
        value_obs[] = get(label_to_val, selected_label, 0.0)
    end

    label_el = DOM.label(p.label; style="font-size: 12px; font-weight: 600; color: $(TEXT_SECONDARY);")
    container = DOM.div(label_el, dd; style="margin-bottom: 8px;")
    return container, value_obs
end

"""Create Start/Stop/Reset buttons + status display.

Returns (buttons_dom, status_dom, start_btn, stop_btn, reset_btn_or_nothing, status_obs, status_class).
"""
function make_start_stop_buttons(; include_reset=false)
    start_btn = Bonito.Button("Start"; class="srt-btn srt-btn-start")
    stop_btn  = Bonito.Button("Stop";  class="srt-btn srt-btn-stop")

    btns = Any[start_btn, stop_btn]
    reset_btn = nothing
    if include_reset
        reset_btn = Bonito.Button("Reset"; class="srt-btn srt-btn-reset")
        push!(btns, reset_btn)
    end

    btn_area = DOM.div(btns...;
        style="display: flex; justify-content: center; margin-bottom: 8px;")

    status_obs = Observable("Idle")
    status_class = Observable("srt-status srt-status-idle")
    status_el = DOM.div(status_obs; class=status_class)

    return btn_area, status_el, start_btn, stop_btn, reset_btn, status_obs, status_class
end
