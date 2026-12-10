# Licence of the data, parameters and results

The code (`src/` and `scripts/`) is under the MIT licence (file `LICENSE`).

The parameter files (`data/params/`), the processed series (`data/processed/`) and the model results (`results/`, `model-guide/`) are licensed under the
[Creative Commons Attribution 4.0 International licence (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/legalcode).
You may share and adapt them, also commercially, if you give appropriate credit to the authors and indicate changes.

The raw data are **not** part of this repository. They belong to their publishers and keep their own terms. `data/raw/MANIFEST.csv` lists the
source URL, the retrieval date and a checksum of every raw file, and `scripts/00_download_data.jl` retrieves the files that are openly available.
The processed series in `data/processed/` and the parameters in `data/params/` are derived from these sources; each entry records its source.
