"""
    build_app(config::AppConfig) → Bonito.App

Generate a complete Bonito app from an AppConfig.
Connects to the simulator runtime via TCP using the shared monitor protocol.
"""
function build_app(config::AppConfig)
    # ── 1. Create shared TCP client ───────────────────────────────
    client = TcpClient(;
        stream_port=config.stream_port,
        param_port=config.param_port,
    )
    ensure_connected!(client)

    return App() do session::Session
        # ── 2. Build sidebar widgets ────────────────────────────
        sidebar_children = Any[DOM.h3(config.title)]
        widget_map = OrderedDict{String, Observable}()

        # Group params preserving order
        groups = OrderedDict{String, Vector{ParamDef}}()
        for p in config.params
            push!(get!(groups, p.group, ParamDef[]), p)
        end

        for (group_name, param_list) in groups
            if !isempty(group_name)
                push!(sidebar_children, DOM.hr())
                push!(sidebar_children, DOM.h4(group_name))
            end
            for p in param_list
                el, obs = p.kind == :dropdown ? make_dropdown(p) : make_slider(p)
                push!(sidebar_children, el)
                widget_map[p.key] = obs
            end
        end

        # Start/Stop/Reset
        btn_area, status_el, start_btn, stop_btn, reset_btn, status_obs, status_class =
            make_start_stop_buttons(; include_reset=config.include_reset)

        push!(sidebar_children, DOM.hr(), btn_area, status_el)

        # Click counters (edge detection, matching the earlier UI store pattern)
        start_count = Observable(0)
        stop_count  = Observable(0)
        reset_count = Observable(0)

        prev_reset = Ref(0)

        function sync_params!()
            # Ensure connection is established
            ensure_connected!(client)

            # Read widget values
            wv = Dict{String,Float64}(k => Float64(v[]) for (k, v) in widget_map)
            param_dict = if config.param_builder !== nothing
                config.param_builder(wv)
            else
                copy(wv)
            end
            merge!(param_dict, config.extra_params)
            param_dict["start_cmd"] = Float64(start_count[])
            param_dict["stop_cmd"]  = Float64(stop_count[])

            # Reset momentary trigger
            if config.include_reset
                rc = reset_count[]
                param_dict["reset"] = rc > prev_reset[] ? 1.0 : 0.0
                prev_reset[] = rc
            end

            send_params!(client, param_dict)
        end

        on(start_btn.value) do v
            if v
                @info "Start button clicked in UI"
                start_count[] += 1
                sync_params!()
                start_btn.value[] = false
            end
        end
        on(stop_btn.value) do v
            if v
                @info "Stop button clicked in UI"
                stop_count[] += 1
                sync_params!()
                stop_btn.value[] = false
            end
        end
        if reset_btn !== nothing
            on(reset_btn.value) do v
                if v
                    @info "Reset button clicked in UI"
                    reset_count[] += 1
                    sync_params!()
                    reset_btn.value[] = false
                end
            end
        end

        # Listen to widget changes
        for (key, obs) in widget_map
            on(obs) do _
                sync_params!()
            end
        end

        # Initial parameter sync
        sync_params!()

        sidebar = DOM.div(sidebar_children...; class="srt-sidebar",
            style="width: $(config.sidebar_width); min-width: $(config.sidebar_width);")

        # ── 3. Build WGLMakie 2×2 plot grid ─────────────────────
        plot_cells = Any[]
        # Track observable data per plot for periodic update
        # Each entry: Vector of (signal, x_signal, xs_obs, ys_obs)
        plot_trace_obs = Vector{Vector{Tuple{String,String,Observable,Observable}}}()
        plot_axes = Axis[]

        makie_theme = Theme(
            backgroundcolor = RGBAf(0.06, 0.06, 0.14, 1),
            Axis = (
                backgroundcolor = RGBAf(0.08, 0.08, 0.18, 1),
                xgridcolor = RGBAf(1, 1, 1, 0.08),
                ygridcolor = RGBAf(1, 1, 1, 0.08),
                xlabelcolor = TEXT_PRIMARY,
                ylabelcolor = TEXT_PRIMARY,
                xticklabelcolor = TEXT_SECONDARY,
                yticklabelcolor = TEXT_SECONDARY,
                titlecolor = :white,
                bottomspinecolor = RGBAf(1,1,1,0.2),
                topspinecolor = RGBAf(1,1,1,0.2),
                leftspinecolor = RGBAf(1,1,1,0.2),
                rightspinecolor = RGBAf(1,1,1,0.2),
            ),
        )

        for plot_def in config.plots
            fig = with_theme(makie_theme) do
                Figure(; size=(580, 360))
            end
            ax = Axis(fig[1,1];
                title=plot_def.title,
                xlabel=plot_def.xaxis,
                ylabel=plot_def.yaxis,
            )
            push!(plot_axes, ax)

            traces = Tuple{String,String,Observable,Observable}[]
            colors = Makie.wong_colors()
            for (i, t) in enumerate(plot_def.traces)
                ys = Observable(Float64[0.0])
                xs_data = Observable(Float64[0.0])
                c = t.color !== nothing ? t.color : colors[mod1(i, length(colors))]

                if t.mode == :scatter
                    scatter!(ax, xs_data, ys; label=t.label, color=c,
                             markersize=4, alpha=0.6)
                else
                    lines!(ax, xs_data, ys; label=t.label, color=c, linewidth=1.5)
                end
                push!(traces, (t.signal, plot_def.x_signal, xs_data, ys))
            end

            if length(plot_def.traces) > 1
                axislegend(ax; position=:rt, backgroundcolor=RGBAf(0,0,0,0.4),
                           labelcolor=:white, framecolor=RGBAf(1,1,1,0.1))
            end

            push!(plot_trace_obs, traces)
            push!(plot_cells, DOM.div(fig; class="srt-plot-cell"))
        end

        plot_grid = DOM.div(plot_cells...; class="srt-plot-grid")

        # ── 4. Periodic update loop ─────────────────────────────
        prev_reset = Ref(0)
        prev_start = Ref(0)
        prev_stop  = Ref(0)
        interval_s = config.interval_ms / 1000.0

        Base.errormonitor(@async begin
            @info "Update loop task started" session_id=session.id
            # Wait for connection to be established
            while !isready(session)
                sleep(0.1)
                if session.status === Bonito.CLOSED
                    @info "Session closed before connection became ready" session_id=session.id
                    return
                end
            end
            @info "Connection ready, entering update loop" session_id=session.id

            while isopen(session)
                try
                    sleep(interval_s)
                    @debug "Update loop tick" session_id=session.id

                    # Ensure TCP client is connected
                    ensure_connected!(client)

                    # Update plot data and rescale axes
                    for (i, traces) in enumerate(plot_trace_obs)
                        ax = plot_axes[i]
                        updated = false
                        for (signal, x_signal, xs_obs, ys_obs) in traces
                            new_xs = get_history(client, x_signal)
                            new_ys = get_history(client, signal)
                            if !isempty(new_xs) && !isempty(new_ys)
                                # Truncate to same length
                                n = min(length(new_xs), length(new_ys))
                                xs_obs[] = new_xs[1:n]
                                ys_obs[] = new_ys[1:n]
                                updated = true
                            end
                        end
                        if updated
                            autolimits!(ax)
                        end
                    end

                    # Update status
                    running_val  = get_latest(client, "running")
                    elapsed_val  = get_latest(client, "elapsed")
                    duration_val = get_latest(client, "duration")
                    is_running = running_val !== nothing && running_val >= 0.5
                    elapsed_s  = something(elapsed_val, 0.0)
                    dur_s      = something(duration_val, 30.0)

                    if is_running
                        status_obs[]   = "Running: $(round(elapsed_s; digits=1)) / $(round(Int, dur_s)) s"
                        status_class[] = "srt-status srt-status-running"
                    elseif elapsed_s > 0.5
                        status_obs[]   = "Finished: $(round(elapsed_s; digits=1)) s"
                        status_class[] = "srt-status srt-status-finished"
                    else
                        status_obs[]   = "Idle"
                        status_class[] = "srt-status srt-status-idle"
                    end
                catch e
                    e isa EOFError && break
                    @warn "Update loop error" exception=(e, catch_backtrace())
                end
            end
        end)

        # ── 5. Full layout ──────────────────────────────────────
        layout = DOM.div(GLOBAL_CSS, DOM.div(sidebar, plot_grid; class="srt-main"))
        return layout
    end
end

"""
    serve_app(config::AppConfig) → Bonito.Server

Build and serve a Bonito app. Blocks until interrupted.
"""
function serve_app(config::AppConfig)
    app = build_app(config)
    server = Bonito.Server(app, "0.0.0.0", config.port)
    @info "SRTBonito UI running" url="http://localhost:$(config.port)"
    return server
end
