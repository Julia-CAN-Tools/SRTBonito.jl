module SRTBonito

using Bonito
using WGLMakie
using Observables
using Sockets
using Makie
using OrderedCollections: OrderedDict
using PrecompileTools

include("tcp_client.jl")
include("config.jl")
include("components.jl")
include("app_builder.jl")

export TcpClient, connect_stream!, connect_params!, send_params!,
       get_history, get_latest, close!
export AppConfig, ParamDef, PlotDef, TraceDef
export build_app, serve_app

function __init__()
    WGLMakie.activate!(; resize_to = :parent)
end

@setup_workload begin
    config = AppConfig(
        title = "PrecompileDummy",
        port = 8999,
        stream_port = 9991,
        param_port = 9990,
        params = [
            ParamDef(key="p1", label="Param 1", min=0.0, max=10.0, step=0.1, default=1.0, group="Group"),
        ],
        plots = [
            PlotDef(graph_id="graph-1", title="Plot 1", traces=[
                TraceDef(signal="sig1", label="Sig 1"),
            ], yaxis="Y Axis"),
        ]
    )
    @compile_workload begin
        try
            app = build_app(config)
        catch
        end

        fig = Figure()
        ax = Axis(fig[1, 1])
        lines!(ax, [0.0, 1.0], [0.0, 1.0])
        try
            Bonito.jsrender(Session(), fig)
        catch
        end
    end
end

end
