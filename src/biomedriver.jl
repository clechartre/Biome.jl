module BiomeDriver

using ..Biome: BiomeModel, MechanisticModel, BaseModel, BIOME4Model, BIOMEDominanceModel, WissmannModel, KoppenModel, ThornthwaiteModel, TrollPaffenModel,
        BIOME4, AbstractPFTList, PFTClassification,
        P0, G, CP, T0, M, R0,
        runmodel, change_type, assign_biome as base_assign_biome,
        initialize_environmental_variables, get_characteristic, niche_predictors,
        select_noncovarying_predictors, DEFAULT_MAX_NICHE_PREDICTORS, NICHE_MARGIN,
        NeedleleafEvergreenPFT, BroadleafEvergreenPFT, NeedleleafDeciduousPFT,
        BroadleafDeciduousPFT, C3GrassPFT, C4GrassPFT
using ..Biome.BIOME4: assign_biome as biome4_assign_biome, assign_biome_dominance

# Standard library
using Statistics
using Missings
using Base.Threads

# Third-party
using ArgParse
using NCDatasets
import ArchGDAL
using Rasters
using DimensionalData

export ModelSetup, execute

mutable struct ModelSetup{M<:BiomeModel, T<:Real}
    model::M
    lon::AbstractVector{<:Real}
    lat::AbstractVector{<:Real}
    co2::T
    rasters::NamedTuple
    pftlist::Union{AbstractPFTList,Nothing}
    biome_assignment::Union{Function, Nothing}
    int_type::Type{<:Integer}
    float_type::Type{<:AbstractFloat}
    max_niche_predictors::Union{Int,Nothing}
end

function ModelSetup(Model::BiomeModel;
                    co2::Real = 378.0,
                    pftlist::Union{AbstractPFTList,Nothing} = nothing,
                    biome_assignment::Union{Function,Nothing} = nothing,
                    fill_value::Real = -9999.0,
                    max_niche_predictors::Union{Integer,Nothing} = DEFAULT_MAX_NICHE_PREDICTORS,
                    kwargs...)

    isnothing(max_niche_predictors) || max_niche_predictors >= 1 ||
        throw(ArgumentError("max_niche_predictors must be at least 1, or nothing for no cap"))

    # Separate out raster arguments from others
    raster_dict = Dict{Symbol,Raster}()
    for (key, val) in kwargs
        if val isa Raster
            raster_dict[key] = val
        end
    end

    # Ensure required keys exist
    @assert :tas in keys(raster_dict) "A `tas` raster must be provided."
    @assert :pr in keys(raster_dict) "A `pr` raster must be provided."

    # Use the element type of the first raster as the canonical type,
    # but drop Missing so float_type is the non-missing element type.
    first_raster = first(values(raster_dict))
    # Integer rasters (e.g. Int32, Int64) are promoted to a float type (Float64),
    # since the models work with fractional values.
    float_type = float(Missings.nonmissingtype(eltype(first_raster)))

    # Ensure raster element types (ignoring Missing) match the target type and detect missing values.
    type_mismatch = any(r -> Missings.nonmissingtype(eltype(r)) != float_type, values(raster_dict))

    if type_mismatch
        # Convert Rasters
        @warn "Raster element types do not match $(float_type). Converting all rasters to $float_type and replacing missing with $fill_value."
        for (k, r) in pairs(raster_dict)
            data = Array(r)
            fillv = convert(float_type, fill_value)
            dataf = convert.(float_type, coalesce.(data, fillv))
            raster_dict[k] = Raster(dataf, dims=dims(r), name=k)
        end
    end

    # Resolve the default PFT list here so it is converted to the raster float type below.
    if pftlist === nothing && Model isa MechanisticModel
        pftlist = get_pft_list(Model)
    end

    # Make sure the PFT list uses the same float type as the rasters. This is
    # checked independently of `type_mismatch`: rasters can all share one type
    # (e.g. Float32) that differs from the PFT list's (e.g. Float64).
    if pftlist !== nothing
        pft_params = typeof(pftlist).parameters
        pft_float_type = (!isempty(pft_params) && pft_params[1] isa Type && pft_params[1] <: Real) ?
                         pft_params[1] : nothing
        if pft_float_type !== nothing && pft_float_type != float_type
            @warn "Converting PFT list from $(pft_float_type) to $(float_type) to match raster data types."
            pftlist = change_type(pftlist, float_type)
        end
    end

    # Convert CO2 to the raster non-missing element type
    co2 = convert(float_type, co2)

    # Convert Dict to NamedTuple (keeps keys as symbols)
    rasters = (; (Symbol(k) => v for (k, v) in raster_dict)...)

    # Extract longitude and latitude from the tas raster (which is mandatory for all models)
    # so ok to refer to
    lon = collect(lookup(rasters[:tas], X))
    lat = collect(lookup(rasters[:tas], Y))

    if biome_assignment === nothing
        if Model isa BIOMEDominanceModel
            biome_assignment = assign_biome_dominance
        elseif Model isa BIOME4Model
            biome_assignment = biome4_assign_biome
        else
            biome_assignment = base_assign_biome
        end
    end

    return ModelSetup(Model, lon, lat, co2, rasters, pftlist, biome_assignment, Int64, float_type,
                      isnothing(max_niche_predictors) ? nothing : Int(max_niche_predictors))
end

function execute(
    setup::ModelSetup;
    bounds::Union{Tuple{X,Y}, Nothing} = nothing,
    outfile::Union{String, Nothing}=nothing,
    pft_parametrization::Bool = false,
    vif_threshold::Real = 10.0,
    niche_predictors = nothing,
)
    M = setup.model
    pftlist = setup.pftlist
    env_raster = setup.rasters
    BiomeDriver._simulate!(
        M,
        setup.co2,
        pftlist,
        env_raster;
        bounds=bounds,
        outfile=outfile,
        biome_assignment=setup.biome_assignment,
        pft_parametrization=pft_parametrization,
        vif_threshold=vif_threshold,
        niche_predictors=niche_predictors,
        max_niche_predictors=setup.max_niche_predictors,
    )
end

function _simulate!(
        model::BiomeModel,
        co2::T,
        pftlist,
        env_raster::NamedTuple;
        bounds::Union{Tuple{X,Y}, Nothing} = nothing,
        outfile::Union{String, Nothing} = nothing,
        biome_assignment::Union{Function, Nothing} = nothing,
        pft_parametrization::Bool = false,
        vif_threshold::Real = 10.0,
        niche_predictors = nothing,
        max_niche_predictors::Union{Integer,Nothing} = DEFAULT_MAX_NICHE_PREDICTORS,
    ) where {T<:Real}

    if biome_assignment === nothing
        if model isa BIOMEDominanceModel
            biome_assignment = assign_biome_dominance
        elseif model isa BIOME4Model
            biome_assignment = biome4_assign_biome
        else
            biome_assignment = base_assign_biome
        end
    end

    if pftlist === nothing
        @warn "No pftlist provided, using default PFT classification."
        pftlist = get_pft_list(model) # FIXME we should specify the type here
    end

    numofpfts = (pftlist !== nothing) ? length(pftlist.pft_list) : 0
    dz = T[5, 10, 15, 30, 40, 100]

    # Cut the input rasters to bounds
    env_raster = isnothing(bounds) ? env_raster :
    (ref = env_raster[:tas][bounds...];
     map(r -> crop(r; to=ref, dims=(X, Y)), env_raster))

    # reference grid (after subsetting)
    ref = env_raster[:tas]

    # The models that rank PFTs by NPP · f / D (not BIOME4's rule-based
    # competition) get their niche predictors screened and their decline-zone
    # widths from the grid before the run.
    niche_predictors_by_pft = nothing
    if model isa Union{BIOMEDominanceModel, BaseModel}
        niche_predictors_by_pft = _screen_niche_predictors(
            env_raster, pftlist, dz, co2;
            threshold=vif_threshold,
            predictors=niche_predictors,
            max_predictors=max_niche_predictors,
        )
    end

    lon = collect(lookup(ref, X))
    lat = collect(lookup(ref, Y))
    cntx = length(lon)
    cnty = length(lat)

    if !pft_parametrization
        println("Processing grid: cntx=$cntx, cnty=$cnty")
        println("Bounds: X $(extrema(lon)), Y $(extrema(lat))")
    end

    x_dim = dims(ref, X)
    y_dim = dims(ref, Y)

    if isnothing(outfile)
        # We don't make a file
        output_stack = create_output_rasterstack(model, x_dim, y_dim, cntx, cnty, numofpfts, pft_parametrization)

    else
        if isfile(outfile)
            if !pft_parametrization
                println("File $outfile already exists. Resuming from last processed row.")
            end
            output_dataset = NCDataset(outfile, "a")
            stored_lon = Array(output_dataset["lon"][:])
            stored_lat = Array(output_dataset["lat"][:])
            if length(stored_lon) != cntx || length(stored_lat) != cnty ||
               !all(isapprox.(stored_lon, lon)) || !all(isapprox.(stored_lat, lat))
                close(output_dataset)
                error("Existing output file $outfile has grid $(length(stored_lon)) x $(length(stored_lat)), " *
                      "but this run uses $(cntx) x $(cnty). Move or remove the incompatible checkpoint before resuming.")
            end
            output_stack = load_existing_rasterstack(output_dataset, model, x_dim, y_dim, numofpfts, pft_parametrization)
        else
            output_dataset = NCDataset(outfile, "c")
            if !pft_parametrization
                println("Creating new output file: $outfile")
            end
            create_output_variables(output_dataset, model, lon, lat, cntx, cnty, numofpfts, pft_parametrization)
            output_stack = create_output_rasterstack(model, x_dim, y_dim, cntx, cnty, numofpfts, pft_parametrization)
        end
    end

    # Create a lock for thread-safe file I/O
    file_lock = ReentrantLock()

    # Loop over all grid cells
    Threads.@threads for y in 1:cnty
        if !pft_parametrization
            println("Processing y index $y")
        end
        lat_val = lat[y]

        # Check if the row is already processed using the primary variable
        primary_var = get_primary_variable(model, pft_parametrization)
        if pft_parametrization
            # For parametrization mode, check across all PFTs at this row
            if all(output_stack[primary_var][:, y, :] .!= -9999.0)
                if !pft_parametrization
                    println("Row $y already processed, skipping.")
                end
                continue
            end
        else
            if all(output_stack[primary_var][:, y] .!= -9999.0)
                if !pft_parametrization
                    println("Row $y already processed, skipping.")
                end
                continue
            end
        end

        env_chunks = Dict{Symbol, Any}()

        for x in 1:cntx
            lon_val = lon[x]

            empty!(env_chunks)

            for (var, raster) in pairs(env_raster)
                if ndims(raster) == 2
                    # 2D raster: store scalar directly, replacing missing with the fill value
                    # so the skip test below always evaluates to a Bool
                    env_chunks[var] = coalesce(raster[x, y], -9999.0)
                else
                    # 3D raster: extract the full vector at (x,y,:)
                    chunk = Array(raster[x, y, :])
                    env_chunks[var] = uniform_fill_value(chunk)
                end
            end

            # Skip cell if any provided core environmental variable is missing
            # (climate envelope models only need tas and pr)
            _is_fill_cell(env_chunks) && continue

            process_cell(
                x,
                y,
                lat_val,
                lon_val,
                co2,
                env_chunks,
                dz,
                output_stack,
                model,
                pftlist,
                biome_assignment,
                pft_parametrization,
                niche_predictors_by_pft,
            )
        end

        # Sync to NetCDF every 10 rows with thread-safe locking
        if isnothing(outfile)
            continue
        else
            if y % 10 == 0
                lock(file_lock) do
                    sync_rasterstack_to_netcdf(output_stack, output_dataset, model)
                end
            end
        end
    end

    # Final sync before closing (lock ensures thread-safe access)
    if isnothing(outfile)
        return output_stack
    else
        lock(file_lock) do
            sync_rasterstack_to_netcdf(output_stack, output_dataset, model)
            close(output_dataset)
        end
    end
end

"""
    create_output_rasterstack(model, x_dim, y_dim, cntx, cnty, numofpfts, pft_parametrization)

Create a RasterStack for output variables based on the model type, preserving
the X/Y dimension objects from the reference Raster.
"""
function create_output_rasterstack(model::BiomeModel, x_dim, y_dim, cntx, cnty, numofpfts, pft_parametrization::Bool=false)
    schema = get_output_schema(model; pft_parametrization=pft_parametrization)

    rasters = Raster[]
    for (var_name, var_info) in schema
        if var_info.dims == ("lon", "lat")
            raster = Raster(
                fill(-9999.0, cntx, cnty),
                dims=(x_dim, y_dim),
                name=Symbol(var_name)
            )
        elseif var_info.dims == ("lon", "lat", "pft")
            pft_dim = Dim{:pft}(1:numofpfts+1)
            raster = Raster(
                fill(-9999.0, cntx, cnty, numofpfts+1),
                dims=(x_dim, y_dim, pft_dim),
                name=Symbol(var_name)
            )
        end
        push!(rasters, raster)
    end

    return RasterStack(Tuple(rasters))
end

"""
    load_existing_rasterstack(dataset, model, x_dim, y_dim, numofpfts, pft_parametrization)

Load existing data from NetCDF into a RasterStack for resume functionality,
reusing the reference X/Y dimension objects.
"""
function load_existing_rasterstack(dataset, model::BiomeModel, x_dim, y_dim, numofpfts, pft_parametrization::Bool=false)
    schema = get_output_schema(model; pft_parametrization=pft_parametrization)
    rasters = Raster[]

    for (var_name, var_info) in schema
        if haskey(dataset, var_name)
            if var_info.dims == ("lon", "lat")
                data = Array(dataset[var_name][:, :])
                raster = Raster(data, dims=(x_dim, y_dim), name=Symbol(var_name))
            elseif var_info.dims == ("lon", "lat", "pft")
                pft_dim = Dim{:pft}(1:numofpfts+1)
                data = Array(dataset[var_name][:, :, :])
                raster = Raster(data, dims=(x_dim, y_dim, pft_dim), name=Symbol(var_name))
            end
            push!(rasters, raster)
        end
    end

    return RasterStack(Tuple(rasters))
end

# A cell is skipped if any provided core input is missing (fill -9999).
function _is_fill_cell(env_chunks)
    core_vars = filter(v -> haskey(env_chunks, v), (:tas, :pr, :clt, :ksat, :whc))
    return any(core_vars) do var
        val = env_chunks[var]
        val isa AbstractArray ? all(v -> v == -9999.0, val) : val == -9999.0
    end
end

function _screen_niche_predictors(
    env_raster::NamedTuple,
    pftlist::AbstractPFTList,
    dz,
    co2;
    threshold::Real,
    predictors,
    range_quantiles = (0.01, 0.99),
    max_predictors::Union{Integer,Nothing} = DEFAULT_MAX_NICHE_PREDICTORS,
)
    isnothing(max_predictors) || max_predictors >= 1 ||
        throw(ArgumentError("max_predictors must be at least 1 (or nothing for no cap)"))
    predictor_order = Dict(
        pft => niche_predictors(pft; predictors=predictors)
        for pft in pftlist.pft_list
    )
    samples = Dict(
        pft => Dict(predictor => Float64[] for predictor in predictor_order[pft])
        for pft in pftlist.pft_list
    )
    # values in the cells inside all of the PFT's (scalar) constraints, for
    # its own range of each predictor
    range_samples = Dict(
        pft => Dict(predictor => Float64[] for predictor in predictor_order[pft])
        for pft in pftlist.pft_list
    )
    tas_raster = env_raster[:tas]
    lon = collect(lookup(tas_raster, X))
    lat = collect(lookup(tas_raster, Y))

    checked = false
    for y in eachindex(lat), x in eachindex(lon)
        env_chunks = Dict{Symbol,Any}()
        for (var, raster) in pairs(env_raster)
            env_chunks[var] = ndims(raster) == 2 ?
                raster[x, y] : uniform_fill_value(Array(raster[x, y, :]))
        end
        # Same rule as the main loop: skip ocean / missing cells, whose fill
        # values (-9999) would otherwise pass open-sided bounds.
        _is_fill_cell(env_chunks) && continue
        input_dict = Dict{Symbol,Any}(
            :lat => lat[y],
            :lon => lon[x],
            :co2 => co2,
            :p => P0 * (one(co2) - G / (CP * T0))^(CP * M / R0),
            :dz => dz,
        )
        merge!(input_dict, env_chunks)
        env = initialize_environmental_variables((; input_dict...))
        if !checked
            for predictor in unique(Iterators.flatten(values(predictor_order)))
                haskey(env, predictor) || throw(ArgumentError(
                    "niche predictor `$predictor` is not an input: pass it to ModelSetup as a raster " *
                    "(e.g. `ModelSetup(...; $predictor = raster)`) or remove it with set_niche_predictors!"))
            end
            checked = true
        end

        for pft in pftlist.pft_list
            predictors_for_pft = predictor_order[pft]
            cons = get_characteristic(pft, :constraints)
            valid = all(
                haskey(env, predictor) &&
                !(getproperty(env, predictor) isa AbstractArray) &&
                isfinite(getproperty(env, predictor)) &&
                haskey(cons, predictor) &&
                getproperty(env, predictor) >= cons[predictor][1] &&
                getproperty(env, predictor) < cons[predictor][2]
                for predictor in predictors_for_pft
            )
            if valid
                for predictor in predictors_for_pft
                    push!(samples[pft][predictor], Float64(getproperty(env, predictor)))
                end
                if all(
                    !haskey(env, key) || getproperty(env, key) isa AbstractArray ||
                    (bounds[1] <= getproperty(env, key) < bounds[2])
                    for (key, bounds) in pairs(cons)
                )
                    for predictor in predictors_for_pft
                        push!(range_samples[pft][predictor], Float64(getproperty(env, predictor)))
                    end
                end
            end
        end
    end

    kept = Dict{Any,Tuple{Vararg{Symbol}}}(
        pft => select_noncovarying_predictors(
            (; (predictor => values[predictor] for predictor in predictor_order[pft])...);
            predictors=predictor_order[pft],
            threshold=threshold,
            bounds=get_characteristic(pft, :constraints),
            by_order=true,
        )
        for (pft, values) in samples
    )
    # Keep at most `max_predictors` of the screened predictors, in the order of
    # the candidate list (tcm, twm, gdd5/gdd0 first), so a PFT without a finite
    # tcm or gdd bound gives the place to the next bounded predictor.
    if !isnothing(max_predictors)
        for pft in keys(kept)
            kept[pft] = Tuple(Iterators.take(kept[pft], max_predictors))
        end
    end

    # Decline-zone width: NICHE_MARGIN (20 %) of the PFT's own range of each
    # kept predictor, from the bound to the 1 / 99 % quantile of the cells
    # inside all of the PFT's constraints.
    specs = Dict{Any,NamedTuple}()
    for pft in pftlist.pft_list
        widths = Dict{Symbol,Float64}()
        cons = get_characteristic(pft, :constraints)
        for predictor in kept[pft]
            vals = range_samples[pft][predictor]
            isempty(vals) && continue
            lo, hi = cons[predictor]
            lo = isfinite(lo) ? Float64(lo) : quantile(vals, range_quantiles[1])
            hi = isfinite(hi) ? Float64(hi) : quantile(vals, range_quantiles[2])
            hi > lo && (widths[predictor] = NICHE_MARGIN * (hi - lo))
        end
        specs[pft] = (predictors = kept[pft], widths = widths)
    end
    return specs
end

"""
    process_cell(...)

Process a single grid cell for biome classification using RasterStack.
"""
function process_cell(
    x,
    y,
    lat_val,
    lon_val,
    co2::T,
    env_chunks,
    dz,
    output_stack::RasterStack,
    model::BiomeModel,
    pftlist::AbstractPFTList,
    biome_assignment::Function,
    pft_parametrization::Bool = false,
    niche_predictors_by_pft = nothing,
) where {T<:Real}

    primary_var = get_primary_variable(model, pft_parametrization)
    if pft_parametrization
        # For parametrization mode, check if any PFT is already processed at this cell
        if any(output_stack[primary_var][x, y, :] .!= -9999.0)
            if !pft_parametrization
                println("Cell ($x, $y) already processed, skipping.")
            end
            return
        end
    else
        if output_stack[primary_var][x, y] != -9999.0
            if !pft_parametrization
                println("Cell ($x, $y) already processed, skipping.")
            end
            return
        end
    end

    # Calculate atmospheric pressure from elevation (NOTE: your original formula had no elevation input;
    # left unchanged structurally, but verify this is what you intend.)
    p = P0 * (1.0 - (G) / (CP * T0))^(CP * M / R0)

    input_dict = Dict{Symbol, Any}()
    input_dict[:lat] = lat_val
    input_dict[:lon] = lon_val
    input_dict[:co2] = co2
    input_dict[:p] = p
    input_dict[:dz] = dz

    merge!(input_dict, env_chunks)

    input_variables = (; input_dict...)

    # Run the model 
    output = runmodel(
        model,
        input_variables;
        pftlist = pftlist,
        biome_assignment = biome_assignment,
        pft_parametrization = pft_parametrization,
        niche_predictors_by_pft = niche_predictors_by_pft,
    )

    numofpfts = length(pftlist.pft_list)

    # Write results using model-specific function
    process_cell_output(model, x, y, output, output_stack; numofpfts = numofpfts)
end

"""
  get_pft_list(model::Union{BaseModel, BIOME4Model})

Return the AbstractPFTList appropriate for `model`.
"""
function get_pft_list(m::Union{BIOME4Model, BIOMEDominanceModel})
    return BIOME4.PFTClassification()
end

function get_pft_list(m::Union{BaseModel})
    return PFTClassification([
        NeedleleafEvergreenPFT(),
        BroadleafEvergreenPFT(),
        NeedleleafDeciduousPFT(),
        BroadleafDeciduousPFT(),
        C3GrassPFT(),
        C4GrassPFT()
    ])
end

function get_pft_list(::Union{WissmannModel, KoppenModel, ThornthwaiteModel, TrollPaffenModel})
    return PFTClassification()
end

"""
get_primary_variable(model::BiomeModel, pft_parametrization::Bool=false)

Get the primary variable name for each model type (used for checking if processed).
"""
function get_primary_variable(model::Union{BIOME4Model, BIOMEDominanceModel, BaseModel}, pft_parametrization::Bool=false)
    if pft_parametrization
        return :pft_present
    else
        return :biome
    end
end

function get_primary_variable(model::WissmannModel, pft_parametrization::Bool=false)
    return :wissmann_climate_zone
end

function get_primary_variable(model::KoppenModel, pft_parametrization::Bool=false)
    return :koppen_class
end

function get_primary_variable(model::ThornthwaiteModel, pft_parametrization::Bool=false)
    return :thornthwaite_temperature_zone
end

function get_primary_variable(model::TrollPaffenModel, pft_parametrization::Bool=false)
    return :troll_zone
end

"""
process_cell_output(model, x, y, output, output_stack)

Write model output to the RasterStack based on model type.
"""
function process_cell_output(model::Union{BIOME4Model, BIOMEDominanceModel, BaseModel}, x, y, output::NamedTuple, output_stack::RasterStack; numofpfts)
    # Handle parametrization mode output (only has pft_present)
    if haskey(output, :pft_present)
        # In parametrization mode, store PFT presence data if available in output_stack
        if haskey(output_stack, :pft_present)
            pft_data = output.pft_present
            # Handle dimension mismatch: if pft_data is 1D, assign to full slice
            if ndims(pft_data) == 1 && length(pft_data) == numofpfts
                output_stack[:pft_present][x, y, 1:numofpfts] = pft_data
            else
                output_stack[:pft_present][x, y, :] = pft_data
            end
        end
    else
        # Standard mode: write biome, optpft, and npp data
        output_stack[:biome][x, y] = output.biome
        output_stack[:optpft][x, y] = output.optpft
        output_stack[:npp][x, y, :] = output.npp
    end
end

function process_cell_output(model::WissmannModel, x, y, output, output_stack::RasterStack; numofpfts)
    output_stack[:wissmann_climate_zone][x, y] = output.wissmann_climate_zone
end

function process_cell_output(model::KoppenModel, x, y, output, output_stack::RasterStack; numofpfts)
    output_stack[:koppen_class][x, y] = output.koppen_class
end

function process_cell_output(model::ThornthwaiteModel, x, y, output, output_stack::RasterStack; numofpfts)
    output_stack[:thornthwaite_temperature_zone][x, y] = output.thornthwaite_temperature_zone
    output_stack[:thornthwaite_moisture_zone][x, y] = output.thornthwaite_moisture_zone
end

function process_cell_output(model::TrollPaffenModel, x, y, output, output_stack::RasterStack; numofpfts)
    output_stack[:troll_zone][x, y] = output.troll_zone
end

"""
    sync_rasterstack_to_netcdf(output_stack, dataset, model)

Synchronize RasterStack data to NetCDF file.
"""
function sync_rasterstack_to_netcdf(output_stack::RasterStack, dataset, model::BiomeModel)
    schema = get_output_schema(model)

    for (var_name, _) in schema
        if haskey(dataset, var_name)
            dataset[var_name][:] = output_stack[Symbol(var_name)][:]
        end
    end

    # Force write to disk
    sync(dataset)
end

"""
get_output_schema(model::BiomeModel)

Define the output variables and their properties for different biome models.
"""
function get_output_schema(model::Union{BIOME4Model, BIOMEDominanceModel, BaseModel};
                            int_type::Type{<:Integer} = Int,
                            float_type::Type{<:AbstractFloat} = Float64,
                            pft_parametrization::Bool = false)
    if pft_parametrization
        # Parametrization mode: return PFT presence data
        return Dict(
            "pft_present" => (type=Bool, dims=("lon", "lat", "pft"), attrs=Dict("description" => "PFT presence after constraints")),
        )
    else
        # Standard mode: return normal biome output
        return Dict(
            "biome" => (type=Int16, dims=("lon", "lat"), attrs=Dict("description" => "Biome classification")),
            "optpft" => (type=Int16, dims=("lon", "lat"), attrs=Dict("description" => "Dominant PFT")),
            "npp" => (type=Float64, dims=("lon", "lat", "pft"), attrs=Dict("units" => "m²/m²", "description" => "Annual Net primary productivity")),
        )
    end
end

function get_output_schema(model::WissmannModel; pft_parametrization::Bool = false)
    return Dict(
        "wissmann_climate_zone" => (type=Int16, dims=("lon", "lat"), attrs=Dict("description" => "Wissmann climate zone classification")),
    )
end

function get_output_schema(model::KoppenModel; int_type::Type{<:Integer} = Int, pft_parametrization::Bool = false)
    return Dict(
    "koppen_class" => (type = int_type, dims = ("lon", "lat"), attrs = Dict("description" => "Köppen-Geiger climate classification"))
    )
end

function get_output_schema(model::ThornthwaiteModel; int_type::Type{<:Integer} = Int, pft_parametrization::Bool = false)
    return Dict(
    "thornthwaite_temperature_zone" => (type = int_type, dims = ("lon", "lat"), attrs = Dict("description" => "Thornthwaite temperature zone")),
    "thornthwaite_moisture_zone"    => (type = int_type, dims = ("lon", "lat"), attrs = Dict("description" => "Thornthwaite moisture zone"))
    )
end

function get_output_schema(model::TrollPaffenModel; int_type::Type{<:Integer} = Int, pft_parametrization::Bool = false)
    return Dict(
    "troll_zone" => (type = int_type, dims = ("lon", "lat"), attrs = Dict("description" => "Troll-Paffen climate zone"))
    )
end

"""
    get_required_dimensions(model::BiomeModel, cntx, cnty)

Get the dimensions required for each model type.
"""
function get_required_dimensions(model::Union{BIOME4Model, BIOMEDominanceModel, BaseModel}, cntx, cnty; numofpfts)
    return Dict(
        "lon" => cntx,
        "lat" => cnty,
        "pft" => numofpfts+1
    )
end

function get_required_dimensions(model::Union{WissmannModel, KoppenModel, ThornthwaiteModel, TrollPaffenModel}, cntx, cnty; kwargs...)
    return Dict(
        "lon" => cntx,
        "lat" => cnty
    )
end

"""
    create_output_variables(dataset, model, lon, lat, cntx, cnty)

Create output variables in NetCDF dataset based on the model type.
"""
function create_output_variables(dataset, model::BiomeModel, lon::AbstractVector{T}, lat::AbstractVector{T}, cntx, cnty, numofpfts::U, pft_parametrization::Bool=false) where {T<:Real, U<:Int}
    # Define dimensions
    dims = get_required_dimensions(model, cntx, cnty; numofpfts=numofpfts)
    for (name, size) in dims
        defDim(dataset, name, size)
    end

    # Define coordinate variables
    lon_var = defVar(dataset, "lon", T, ("lon",), attrib=Dict("units" => "degrees_east"))
    lat_var = defVar(dataset, "lat", T, ("lat",), attrib=Dict("units" => "degrees_north"))

    # Fill coordinate variables (already plain vectors from Rasters.lookup)
    lon_var[:] = lon
    lat_var[:] = lat

    # Define model-specific variables
    schema = get_output_schema(model; pft_parametrization=pft_parametrization)

    for (var_name, var_info) in schema
        var = defVar(dataset, var_name, var_info.type, var_info.dims, attrib=var_info.attrs)

        # Initialize with fill values
        if var_info.dims == ("lon", "lat")
            var[:, :] = fill(-9999, cntx, cnty)
        elseif var_info.dims == ("lon", "lat", "pft")
            var[:, :, :] = fill(-9999, cntx, cnty, numofpfts+1)
        end
    end

    # Add global attributes
    dataset.attrib["title"] = "$(typeof(model)) output"
    dataset.attrib["institution"] = "WSL"
    dataset.attrib["source"] = "BIOME Model Suite"
    dataset.attrib["model"] = string(typeof(model))
end

"""
    uniform_fill_value(data; fill_value=-9999.0)

Replace missing and fill values with a uniform fill value.
"""
function uniform_fill_value(data::Array{T,N}; fill_value=-9999.0) where {T,N}
    fill_value = convert(T, fill_value)
    data .= Array{T}(coalesce.(data, fill_value))
    return data
end

"""
    parse_command_line()

Parse command-line arguments for the BIOME model driver.
"""
function parse_command_line()
    s = ArgParseSettings()
    @add_arg_table! s begin
        "--co2"
        help = "CO2 concentration"
        arg_type = Real
        default = 400.0

        "--tasfile"
        help = "Path to the temperature file"
        arg_type = String

        "--prfile"
        help = "Path to the precipitation file"
        arg_type = String

        "--sunfile"
        help = "Path to the cloud cover file"
        arg_type = String

        "--soilfile"
        help = "Path to the saturated conductivity file"
        arg_type = String

        "--year"
        help = "Year of prediction from the climatology files"
        arg_type = String

        "--model"
        help = "Which prediction model to use"
        arg_type = String
        default = "biome4"
    end
    return parse_args(s)
end

"""
    main()

Entry point for command-line execution.
"""
function main()
    args = parse_command_line()

    execute!(
        args["co2"],
        args["tasfile"],
        args["prfile"],
        args["sunfile"],
        args["soilfile"],
        args["year"],
        args["model"]
    )
end

# Make sure main is called
if abspath(PROGRAM_FILE) == @__FILE__
    main()
end

end # module
