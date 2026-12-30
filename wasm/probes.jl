# Entry points that write and read BeerJSON documents, compiled to WebAssembly by run.jl.
# Each probe returns a number, which run.jl compares with native Julia:
#
# - the writing probes (`w`) take numbers: a document is built from them, as brewing
#   software builds one from its own values, written with `tojson(doc; validate = false)`,
#   and the probe returns the digest of the text;
# - the reading probes (`r`) take the text of a document, as a host that reads a file passes
#   it, read it with `fromjsontext`, and return a number computed from the document.

using BeerJSON, WasmTarget

const I, T = Int64, Float64

percent(x::Float64) = PercentType{I, T}(unit = PercentUnitType("%"), value = x)
kilograms(x::Float64) = MassType{I, T}(unit = MassUnitType("kg"), value = x)
litres(x::Float64) = VolumeType{I, T}(unit = VolumeUnitType("l"), value = x)
celsius(x::Float64) = TemperatureType{I, T}(unit = TemperatureUnitType("C"), value = x)
minutes(x::Float64) = TimeType{I, T}(unit = TimeUnitType("min"), value = x)

# a recipe with a single step mash, a boil, a fermentation and a tasting, sized by `pale_kg`:
# with numbers that are whole, small, large and repeating, optional fields set and left out,
# booleans, strings with escapes, and enumerations; its fermentables are left empty (see
# `build_document_with_additions`), but the writers of all the types the document can hold
# are compiled
function build_document(pale_kg::Float64)
    mash = MashProcedureType{I, T}(
        name = "Single infusion", grain_temperature = celsius(20.0),
        mash_steps = [MashStepType{I, T}(name = "Saccharification", type = MashStepTypeEnum("infusion"),
                                         amount = litres(2.6 * pale_kg), step_temperature = celsius(67.0),
                                         step_time = minutes(60.0)),
                      MashStepType{I, T}(name = "Mash out", type = MashStepTypeEnum("temperature"),
                                         step_temperature = celsius(76.0), step_time = minutes(10.0),
                                         description = "a \"quoted\" step/with\\escapes\tand é")])
    boil = BoilProcedureType{I, T}(
        pre_boil_size = litres(27.5), boil_time = minutes(60.0),
        boil_steps = [BoilStepType{I, T}(name = "Chill", chilling_type = BoilStepChillingTypeEnum("inline"),
                                         end_temperature = celsius(pale_kg / 3))])
    fermentation = FermentationProcedureType{I, T}(
        name = "Ale", fermentation_steps = [FermentationStepType{I, T}(
            name = "Primary", start_temperature = celsius(18.0), step_time = TimeType{I, T}(
                unit = TimeUnitType("day"), value = 14.0), free_rise = true,
            end_gravity = GravityType{I, T}(unit = GravityUnitType("sg"), value = 1.0 + pale_kg / 450))])
    recipe = RecipeType{I, T}(
        name = "Bitter", type = RecipeTypeEnum("all grain"), author = "",
        batch_size = litres(23.0), efficiency = EfficiencyType{I, T}(brewhouse = percent(72.0)),
        ingredients = IngredientsType{I, T}(fermentable_additions = FermentableAdditionType{I, T}[]),
        mash = mash, boil = boil, fermentation = fermentation, notes = "Line one\nline two",
        original_gravity = GravityType{I, T}(unit = GravityUnitType("sg"), value = 1.0 + pale_kg / 100),
        alcohol_by_volume = percent(1.0e-7 * pale_kg),
        taste = TasteType{I, T}(notes = "", rating = pale_kg),
        carbonation = 2.4 * pale_kg * 1.0e22)
    return BeerJSONParser{I, T}(beerjson = BeerJSONContent{I, T}(version = 1.0, recipes = [recipe]))
end

# the same recipe with its pale malt, crystal malt and hop: with both options of the amounts,
# and extra properties holding strings, numbers, booleans, null, arrays and objects
function build_document_with_additions(pale_kg::Float64)
    extra = Dict{String, Any}()
    extra["supplier"] = "a \"quoted\" name/with\\escapes\tand é"
    extra["lot"] = 42
    extra["moisture"] = pale_kg / 3
    extra["organic"] = true
    extra["certificate"] = nothing
    tags = Any[]
    push!(tags, "base")
    push!(tags, 1.0e-7 * pale_kg)
    extra["tags"] = tags
    analysis = Dict{String, Any}()
    analysis["protein"] = 10.5
    analysis["notes"] = Any[]
    extra["analysis"] = analysis
    pale = FermentableAdditionType{I, T}(
        name = "Pale Ale Malt", type = FermentableTypeEnum("grain"), origin = "UK",
        yield = YieldType{I, T}(fine_grind = percent(81.0)),
        color = ColorType{I, T}(unit = ColorUnitType("Lovi"), value = 3.0),
        amount = kilograms(pale_kg), _extra = extra)
    crystal = FermentableAdditionType{I, T}(
        name = "Crystal 60", type = FermentableTypeEnum("grain"),
        yield = YieldType{I, T}(fine_grind = percent(74.0), potential = GravityType{I, T}(
            unit = GravityUnitType("sg"), value = 1.034)),
        color = ColorType{I, T}(unit = ColorUnitType("Lovi"), value = 60.0),
        amount = kilograms(pale_kg / 10), _extra = Dict{String, Any}())
    hop = HopAdditionType{I, T}(
        name = "East Kent Goldings", form = HopVarietyFormEnum("pellet"),
        alpha_acid = percent(5.5),
        timing = TimingType{I, T}(use = UseType("add_to_boil"), time = minutes(60.0)),
        amount = MassType{I, T}(unit = MassUnitType("g"), value = 28.0 * pale_kg),
        _extra = Dict{String, Any}())
    mash = MashProcedureType{I, T}(
        name = "Single infusion", grain_temperature = celsius(20.0),
        mash_steps = [MashStepType{I, T}(name = "Saccharification", type = MashStepTypeEnum("infusion"),
                                         amount = litres(2.6 * pale_kg), step_temperature = celsius(67.0),
                                         step_time = minutes(60.0))])
    recipe = RecipeType{I, T}(
        name = "Bitter", type = RecipeTypeEnum("all grain"), author = "",
        batch_size = litres(23.0), efficiency = EfficiencyType{I, T}(brewhouse = percent(72.0)),
        ingredients = IngredientsType{I, T}(fermentable_additions = [pale, crystal],
                                            hop_additions = [hop]),
        mash = mash, notes = "Line one\nline two",
        original_gravity = GravityType{I, T}(unit = GravityUnitType("sg"), value = 1.0 + pale_kg / 100),
        ibu_estimate = IBUEstimateType{I, T}(method = IBUMethodType("Tinseth")),
        carbonation = 2.4 * pale_kg * 1.0e22)
    return BeerJSONParser{I, T}(beerjson = BeerJSONContent{I, T}(version = 1.0, recipes = [recipe]))
end

# a digest of `s`, as a probe returns a number: its FNV-1a hash, in the 52 bits of the
# significand of a Float64, so that the comparison with native is exact
digest(s::String) = _finish(_hash(0xcbf29ce484222325, s))

function _hash(h::UInt64, s::String)
    for c in codeunits(s)
        h = (h ⊻ c) * 0x00000100000001b3
    end
    return (h ⊻ 0xff) * 0x00000100000001b3     # (the end of the string)
end
function _hash(h::UInt64, x::Float64)
    u = reinterpret(UInt64, x)
    for k in 0:8:56
        h = (h ⊻ ((u >> k) & 0xff)) * 0x00000100000001b3
    end
    return h
end
_finish(h::UInt64) = Float64(h & 0x000fffffffffffff)

# the document written as in a file, and compact
w1(pale_kg::Float64) = digest(tojson(build_document(pale_kg); pretty = true, validate = false))
w2(pale_kg::Float64) = digest(tojson(build_document(pale_kg); validate = false))
# its length in bytes
w3(pale_kg::Float64) = Float64(ncodeunits(tojson(build_document(pale_kg); pretty = true, validate = false)))
# the recipe with its additions
w4(pale_kg::Float64) = digest(tojson(build_document_with_additions(pale_kg); pretty = true, validate = false))

# --- Reading ---

const Doc = BeerJSONParser{I, T}

# the number of recipes of the document
r1(json::String) = Float64(_nrecipes(fromjsontext(BeerJSONParser, json)))
_nrecipes(doc::Doc) = (r = doc.beerjson.recipes; r === nothing ? 0 : length(r))

# a digest of the name of the first recipe and of the names and amounts of its ingredients
r2(json::String) = _finish(_hash_recipe(0xcbf29ce484222325, fromjsontext(BeerJSONParser, json)))
function _hash_recipe(h::UInt64, doc::Doc)
    rs = doc.beerjson.recipes
    (rs === nothing || isempty(rs)) && return h
    r = first(rs)
    h = _hash(h, r.name)
    ing = r.ingredients
    for f in ing.fermentable_additions
        h = _hash_amount(_hash(h, f.name), f.amount)
    end
    hops = ing.hop_additions
    if hops !== nothing
        for a in hops
            h = _hash_amount(_hash(h, a.name), a.amount)
        end
    end
    cultures = ing.culture_additions
    if cultures !== nothing
        for a in cultures
            h = _hash_amount(_hash(h, a.name), a.amount)
        end
    end
    miscs = ing.miscellaneous_additions
    if miscs !== nothing
        for a in miscs
            h = _hash_amount(_hash(h, a.name), a.amount)
        end
    end
    return h
end
# (the amounts are one of a closed set of types)
function _hash_amount(h::UInt64, a)
    a isa VolumeType{I, T} && return _hash(_hash(h, a.unit.value), a.value)
    a isa MassType{I, T} && return _hash(_hash(h, a.unit.value), a.value)
    a isa UnitType{I, T} && return _hash(_hash(h, a.unit.value), a.value)
    return h
end

# the document read and written back: the digest of its text
r3(json::String) = digest(tojson(fromjsontext(BeerJSONParser, json); pretty = true, validate = false))

# the entries compiled for the reading probes take a JavaScript string
r1_js(json::WasmTarget.WasmExternRef) = r1(WasmTarget.from_js_string(json))
r2_js(json::WasmTarget.WasmExternRef) = r2(WasmTarget.from_js_string(json))
r3_js(json::WasmTarget.WasmExternRef) = r3(WasmTarget.from_js_string(json))

# the texts of the samples of the repository, and of those with recipes
const SAMPLES = joinpath(dirname(@__DIR__), "test", "samples")
const SAMPLE_TEXTS = [read(joinpath(d, f), String) for d in readdir(SAMPLES; join = true)
                      if isdir(d) for f in readdir(d) if endswith(f, ".json")]
const RECIPE_TEXTS = [t for t in SAMPLE_TEXTS if occursin("\"recipes\"", t)]

# each probe: its name, function, the entry compiled for it when it is not the function
# itself (`js`), its argument types, and the arguments it is run with (one call each); a
# probe with `gap = true` is known not to compile yet: it is compiled and reported, but does
# not fail the run
const PROBES = [
    (name = "w1", f = w1, js = nothing, types = (Float64,), args = [(4.5,), (3.7,)], gap = false),
    (name = "w2", f = w2, js = nothing, types = (Float64,), args = [(4.5,)], gap = false),
    (name = "w3", f = w3, js = nothing, types = (Float64,), args = [(3.7,)], gap = false),
    (name = "w4", f = w4, js = nothing, types = (Float64,), args = [(4.5,)], gap = false),
    (name = "r1", f = r1, js = r1_js, types = (String,), args = [(t,) for t in RECIPE_TEXTS], gap = false),
    (name = "r2", f = r2, js = r2_js, types = (String,), args = [(t,) for t in RECIPE_TEXTS], gap = false),
    (name = "r3", f = r3, js = r3_js, types = (String,), args = [(t,) for t in SAMPLE_TEXTS], gap = false),
]
