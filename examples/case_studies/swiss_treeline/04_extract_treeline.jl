# Modelled treeline: pixels where a lowland, montane or subalpine biome touches
# an alpine biome (4-neighbour). Writes <run>_treeline.tif next to each run.
#
#   julia --project=. 04_extract_treeline.jl [run.nc ...]   (default: both runs of step 02)

include("common.jl")

function save_treeline_geotiff(nc_path::String, tif_path::String; epsg::Int=4326)
    A = Raster(nc_path, name="biome", lazy=false)

    src = Int.(A[:,:])
    src[src .== -9999] .= 0

    group_map = Dict{Int,Int}(
        # Lowland
        2=>1, 3=>1, 6=>1, 12=>1, 13=>1, 14=>1, 15=>1, 16=>1, 17=>1, 19=>1, 20=>1,
        # Montane
        4=>2, 5=>2,
        # Subalpine
        7=>3, 8 => 3, 9=>3, 10=>3, 11=>3, 18=>3, 
        # Alpine
        21=>4, 22=>4, 23=>4, 24=>4, 25=>4, 26=>4,
        # Other
        27=>5, 28=>5
    )
    G = similar(src)
    @inbounds for i in eachindex(src)
        v = src[i]
        G[i] = v == 0 ? 0 : get(group_map, v, 0)
    end
    G = Array(G)

    # 4-neighbour adjacency arrays
    up    = vcat(G[1:1, :],   G[1:end-1, :])
    down  = vcat(G[2:end, :], G[end:end, :])
    left  = hcat(G[:, 1:1],   G[:, 1:end-1])
    right = hcat(G[:, 2:end], G[:, end:end])

    treeline34 = ((G .== 3) .& ((up .== 4) .| (down .== 4) .| (left .== 4) .| (right .== 4))) .|
                 ((G .== 4) .& ((up .== 3) .| (down .== 3) .| (left .== 3) .| (right .== 3)))

    treeline24 = ((G .== 2) .& ((up .== 4) .| (down .== 4) .| (left .== 4) .| (right .== 4))) .|
                 ((G .== 4) .& ((up .== 2) .| (down .== 2) .| (left .== 2) .| (right .== 2)))

    treeline14 = ((G .== 1) .& ((up .== 4) .| (down .== 4) .| (left .== 4) .| (right .== 4))) .|
                ((G .== 4) .& ((up .== 1) .| (down .== 1) .| (left .== 1) .| (right .== 1)))

    treeline = treeline34 .| treeline24 .| treeline14

    mask_r = Raster(UInt8.(treeline), dims(A); name="treeline")
    try
        mask_r = setcrs(mask_r, EPSG(epsg))
    catch
    end
    write(tif_path, mask_r; driver="GTiff", options=Dict("COMPRESS"=>"LZW","TILED"=>"YES"), missingval=0, force=true)
end

for nc in (isempty(ARGS) ? [PARAM_NC, UNPARAM_NC] : ARGS)
    save_treeline_geotiff(nc, treeline_tif(nc))
    println("Wrote ", treeline_tif(nc))
end
