##### writing results with provenance #####
#
# Every result directory gets its tables as CSV plus a `provenance.toml` that records what produced them: a hash of the
# parameter values and of every CSV series the parameter file references, the git commit (if the folder is a git
# repository), the Julia and package versions, the date and any extra information (e.g. the numerics).

using SHA, Dates

"SHA-256 hex digest of a file."
file_sha(path::AbstractString) = bytes2hex(open(sha256, path))

# Documentation keys of the parameter file; they do not enter the hash.
const HASH_IGNORED_KEYS = ("source", "note", "retrieved", "basis")

function canonical_toml(x)
    x isa AbstractDict || return x
    return Dict{String,Any}(k => canonical_toml(v) for (k, v) in x if !(k in HASH_IGNORED_KEYS))
end

"""
    params_hash(params_path = default_params_path(); processed_dir = default_processed_dir()) -> String

SHA-256 over the parameters of the TOML file and all CSV files it references (in a fixed order), so any change to a parameter or
to a data series changes the hash. The documentation keys `source`, `note`, `retrieved` and `basis` do not enter the hash, so
editing a note or a retrieval date leaves it unchanged.
"""
function params_hash(params_path::AbstractString = default_params_path();
                     processed_dir::AbstractString = default_processed_dir())
    toml = TOML.parsefile(params_path)
    files = sort(unique(String[e["file"] for e in values(get(toml, "series", Dict())) if e isa AbstractDict && haskey(e, "file")]))
    values_text = sprint(io -> TOML.print(io, canonical_toml(toml); sorted = true))
    parts = [bytes2hex(sha256(values_text)); [string(f, ":", file_sha(joinpath(processed_dir, f))) for f in files]]
    return bytes2hex(sha256(join(parts, "\n")))
end

"""
    git_info(dir = pkgdir(WtECCSTiming)) -> (commit, dirty)

Current git commit of `dir` and whether the working tree has uncommitted changes. `("none", false)` if `dir` is not a git
repository or git is not available.
"""
function git_info(dir::AbstractString = pkgdir(@__MODULE__))
    try
        commit = strip(read(pipeline(`git -C $dir rev-parse HEAD`; stderr = devnull), String))
        dirty = !isempty(strip(read(pipeline(`git -C $dir status --porcelain`; stderr = devnull), String)))
        return (commit = String(commit), dirty = dirty)
    catch
        return (commit = "none", dirty = false)
    end
end

"""
    write_results(dir, tables; params_path = default_params_path(), processed_dir = default_processed_dir(), extra = Dict())

Write each table of `tables` (a `Dict` name => DataFrame) as `dir/name.csv` and a `dir/provenance.toml` describing how
they were produced. Returns the paths written.
"""
function write_results(dir::AbstractString, tables::AbstractDict{<:AbstractString,<:AbstractDataFrame};
                       params_path::AbstractString = default_params_path(),
                       processed_dir::AbstractString = default_processed_dir(),
                       extra::AbstractDict = Dict{String,Any}())
    mkpath(dir)
    paths = String[]
    for (name, df) in sort(collect(tables); by = first)
        path = joinpath(dir, string(name, ".csv"))
        CSV.write(path, df)
        push!(paths, path)
    end
    git = git_info()
    prov = Dict{String,Any}(
        "created" => string(Dates.now()),
        "params_file" => basename(params_path),
        "params_hash" => params_hash(params_path; processed_dir),
        "git_commit" => git.commit,
        "git_dirty" => git.dirty,
        "julia_version" => string(VERSION),
        "package_version" => string(pkgversion(@__MODULE__)),
        "tables" => sort(collect(string.(keys(tables)))),
        "extra" => Dict{String,Any}(string(k) => v for (k, v) in extra))
    ppath = joinpath(dir, "provenance.toml")
    open(io -> TOML.print(io, prov), ppath, "w")
    push!(paths, ppath)
    return paths
end
