##### regression basis for LSMC #####
#
# Polynomials of total degree <= `degree` in the state variables (the log-deviations Y, which differ from
# log prices only by a deterministic shift, so the spanned space is the same), including cross terms.
# Inputs are centred and scaled with training-sample moments for numerical conditioning.

"""
    PolynomialBasis

Monomial basis `∏ᵥ ((x_v − center_v)/scale_v)^{e_jv}` for the exponent rows `e_j` of `exponents`
(first row = constant). Build with `fit_basis`; evaluate with `evaluate_basis`.
"""
struct PolynomialBasis
    exponents::Matrix{Int}      # nbasis × nvars
    center::Vector{Float64}
    scale::Vector{Float64}
end

nbasis(b::PolynomialBasis) = size(b.exponents, 1)

"All exponent vectors of `nvars` variables with total degree ≤ `degree`, ordered by total degree."
function monomial_exponents(nvars::Integer, degree::Integer)
    nvars >= 1 || throw(ArgumentError("nvars must be at least 1"))
    degree >= 0 || throw(ArgumentError("degree must be non-negative"))
    combos = [collect(c) for c in Iterators.product(ntuple(_ -> 0:degree, nvars)...) if sum(c) <= degree]
    sort!(combos; by = c -> (sum(c), reverse(c)))
    return reduce(vcat, (c' for c in combos))
end

"Number of basis functions of total degree ≤ `degree` in `nvars` variables: C(nvars + degree, degree)."
nbasis(nvars::Integer, degree::Integer) = binomial(nvars + degree, degree)

"""
    fit_basis(X, degree) -> PolynomialBasis

Basis of the given total degree for the observations `X[obs, var]`, centred and scaled with the sample
mean and standard deviation (a variable without variation keeps scale 1).
"""
function fit_basis(X::AbstractMatrix{<:Real}, degree::Integer)
    center = vec(mean(X; dims = 1))
    sd = vec(std(X; dims = 1))
    scale = [s > 1e-12 ? s : 1.0 for s in sd]
    return PolynomialBasis(monomial_exponents(size(X, 2), degree), center, scale)
end

"Evaluate the basis at observations `X[obs, var]`; returns an `obs × nbasis` matrix."
function evaluate_basis(b::PolynomialBasis, X::AbstractMatrix{<:Real})
    size(X, 2) == length(b.center) || throw(ArgumentError(
        "X has $(size(X, 2)) variables, the basis was fitted with $(length(b.center))"))
    Xs = (X .- b.center') ./ b.scale'
    A = ones(size(X, 1), nbasis(b))
    for j in 1:nbasis(b), v in axes(b.exponents, 2)
        e = b.exponents[j, v]
        e == 0 && continue
        @views A[:, j] .*= Xs[:, v] .^ e
    end
    return A
end
