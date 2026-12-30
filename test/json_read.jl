# Reading without JSON.jl (src/json_read.jl and the generated readers): the same document as
# `fromjson`, for the numeric types `Int64` and `Float64`

# both readers give the same value, of the same type, written the same way
function same(T, text)
    a = fromjson(T isa UnionAll ? T{Int64, Float64} : T, text)
    b = fromjsontext(T, text)
    return typeof(a) == typeof(b) && a == b && tojson(a; validate = false) == tojson(b; validate = false)
end
# both readers reject the text
rejected(T, text) =
    (try fromjson(T{Int64, Float64}, text); false catch e; e isa SchemaValidationError end) &&
    (try fromjsontext(T, text); false catch e; e isa SchemaValidationError end)

volume(value) = """{"unit": "l", "value": $value}"""

@testset "Reading as fromjson" begin
    @testset "Samples" begin
        for file in SAMPLE_FILES
            text = read(file, String)
            @test same(BeerJSONParser, text)
            @test fromjsontext(BeerJSONParser{Int64, Float64}, text) == fromjsontext(RootType, text)
        end
        @test fromjsontext(BeerJSONParser, read(first(SAMPLE_FILES), String)) isa BeerJSONParser{Int64, Float64}
    end

    @testset "Numbers" begin
        # into `Float64` fields
        for x in ("20", "-0", "-0.0", "0.1", "1E5", "1e-7", "2.2250738585072011e-308", "4.9e-324",
                  "1.7976931348623157e308", "123456789012345678901234567890",
                  "3.14159265358979323846264338327950288", "0.30000000000000004", "9007199254740993")
            @test same(VolumeType, volume(x))
        end
        # out of the range of `Float64`: infinite (which can't be written back)
        for x in ("1e400", "-1e400")
            @test fromjsontext(VolumeType, volume(x)) == fromjson(VolumeType{Int64, Float64}, volume(x))
            @test isinf(fromjsontext(VolumeType, volume(x)).value)
        end
        for _ in 1:200
            x = string(randn() * 10.0^rand(-30:30))
            @test same(VolumeType, volume(x))
        end
        # into `Int64` fields (the value of a time), from integers and whole numbers
        time(value) = """{"unit": "min", "value": $value}"""
        for x in ("60", "-3", "60.0", "1e2", "9223372036854775807", "-9223372036854775808")
            @test same(TimeType, time(x))
        end
        for x in ("60.5", "1e30", "9223372036854775808", "true", "\"60\"", "null")
            @test rejected(TimeType, time(x))
        end
        for x in ("true", "\"20\"", "null", "[]", "{}")
            @test rejected(VolumeType, volume(x))
        end
        # other numeric types are read by `fromjson`
        @test_throws ArgumentError fromjsontext(VolumeType{Int64, BigFloat}, volume(20))
    end

    @testset "Strings" begin
        for s in ("plain", "é ☃ 🍺", "\\\"quoted\\\" \\\\ \\/ \\b\\f\\n\\r\\t", "\\u00e9\\u2603\\ud83c\\udf7a",
                  "\\u0000\\u001f", "")
            text = """{"beerjson": {"version": 1, "recipes": [{"name": "$s", "type": "all grain", "author": "$s",
                "batch_size": {"unit": "l", "value": 20}, "efficiency": {"brewhouse": {"unit": "%", "value": 72}},
                "ingredients": {"fermentable_additions": []}}]}}"""
            @test same(BeerJSONParser, text)
        end
    end

    @testset "Structure" begin
        recipe(extra) = """{"beerjson": {"version": 1, "recipes": [{"name": "R", "type": "all grain", "author": "",
            "batch_size": {"unit": "l", "value": 20}, "efficiency": {"brewhouse": {"unit": "%", "value": 72}},
            "ingredients": {"fermentable_additions": [$extra]}}]}}"""
        malt(amount; more = "") = """{"name": "Pale", "type": "grain", "yield": {}, "color": {"unit": "Lovi", "value": 3},
            "amount": $amount$more}"""
        # the option of a union: by the unit of the amount
        for amount in ("""{"unit": "kg", "value": 4.5}""", """{"unit": "l", "value": 2}""")
            @test same(BeerJSONParser, recipe(malt(amount)))
        end
        doc = fromjsontext(BeerJSONParser, recipe(malt("""{"unit": "kg", "value": 4.5}""")))
        @test only(only(doc.beerjson.recipes).ingredients.fermentable_additions).amount isa MassType
        @test rejected(BeerJSONParser, recipe(malt("""{"unit": "each", "value": 2}""")))
        @test rejected(BeerJSONParser, recipe(malt("""{"unit": "kg"}""")))
        # optional properties, null or missing; a repeated property keeps its last value
        @test same(BeerJSONParser, recipe(malt("""{"unit": "kg", "value": 4.5}"""; more = """, "origin": null""")))
        @test same(BeerJSONParser, recipe(malt("""{"unit": "kg", "value": 4.5}"""; more = """, "origin": "UK", "origin": "DE" """)))
        # extra properties, nested
        extra = """, "x_lot": {"b": [1, 2.5, null, {"c": "x"}], "a": {}, "e": [], "t": true}, "x_n": 12"""
        @test same(BeerJSONParser, recipe(malt("""{"unit": "kg", "value": 4.5}"""; more = extra)))
        # errors: a required property missing, an unknown property (no extra properties), a
        # value of the wrong kind, null for a required property
        @test rejected(BeerJSONParser, recipe(replace(malt("""{"unit": "kg", "value": 4.5}"""), "\"name\": \"Pale\", " => "")))
        @test rejected(BeerJSONParser, replace(recipe(""), "\"author\": \"\"" => "\"author\": \"\", \"x\": 1"))
        @test rejected(BeerJSONParser, replace(recipe(""), "\"author\": \"\"" => "\"author\": 3"))
        @test rejected(BeerJSONParser, replace(recipe(""), "\"author\": \"\"" => "\"author\": null"))
        @test rejected(BeerJSONParser, "[]")
        @test_throws "missing required property `brewhouse`" fromjsontext(BeerJSONParser, replace(recipe(""),
            "\"brewhouse\"" => "\"lauter\""))
        # an enumeration is not checked when reading, as by `fromjson`
        @test same(BeerJSONParser, replace(recipe(""), "\"all grain\"" => "\"all malt\""))
    end

    @testset "Invalid JSON" begin
        for text in ("", "{", "[1,]", """{"a": 1,}""", "01", "1 2", "tru", "\"a\tb\"", "\"\\x\"", "{\"a\" 1}")
            @test_throws ArgumentError fromjsontext(VolumeType, text)
        end
        # a byte order mark is skipped, as by JSON.jl
        @test same(VolumeType, "\ufeff" * volume(20))
    end

    @testset "A reader for each struct" begin
        M = BeerJSON.BeerJSONTypes
        structs = [getfield(M, n) for n in names(M; all = true) if !startswith(string(n), "#") &&
                   isdefined(M, n) && (t = getfield(M, n); t isa UnionAll && t <: M.AbstractSchemaObject)]
        @test length(structs) == 60
        for S in structs
            for (f, args) in ((BeerJSON._jread, Tuple{Type{S{Int64, Float64}}, BeerJSON.JSONValue, BeerJSON._JContext}),
                              (BeerJSON._jmismatch, Tuple{Type{S{Int64, Float64}}, BeerJSON.JSONValue}))
                m = which(f, args)
                @test endswith(string(m.file), "json_readers.jl")
            end
        end
        text = read(joinpath(SAMPLES, "generic", "recipes.json"), String)
        @test (@inferred Union{Nothing, BeerJSONParser{Int64, Float64}} BeerJSON._jread(
            BeerJSONParser{Int64, Float64}, BeerJSON._jparse(text), BeerJSON._JContext(""))) isa BeerJSONParser
    end
end
