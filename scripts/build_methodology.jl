# Rebuild the model guide (model-guide/model-guide.html): runs scripts 40, 41 and 42.
# Run (repository root):  julia --threads auto --project=. scripts/build_methodology.jl [fast]   (fast skips script 40)
# Prerequisite: experiment results of scripts 20 to 26.
root = dirname(@__DIR__)
fast = "fast" in ARGS
fast || include(joinpath(root, "scripts", "40_methodology_data.jl"))
include(joinpath(root, "scripts", "41_methodology_catalog.jl"))
include(joinpath(root, "scripts", "42_methodology_report.jl"))
