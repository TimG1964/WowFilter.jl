using Documenter, DocumenterCitations, WowFilter

# Every work listed is one whose algorithm, format or code WowFilter uses.
bib = CitationBibliography(joinpath(@__DIR__, "src", "refs.bib"); style = :numeric)

makedocs(
    sitename = "WowFilter.jl",
    authors = "Tim Gebbels",
    modules = [WowFilter],
    repo = Remotes.GitHub("TimG1964", "WowFilter.jl"),
    plugins = [bib],
    format = Documenter.HTML(
        prettyurls = get(ENV, "CI", nothing) == "true",
        edit_link = "master",
        canonical = "https://TimG1964.github.io/WowFilter.jl/stable/",
        assets = ["assets/citations.css"],
        # MathJax, as KaTeX can't refer to an equation by its label.
        mathengine = Documenter.MathJax3(Dict(
            :loader => Dict("load" => ["[tex]/ams"]),
            :tex => Dict(
                "inlineMath" => [["\$", "\$"], ["\\(", "\\)"]],
                "tags" => "ams",
                "packages" => ["base", "ams", "autoload"],
            ),
        )),
    ),
    pages = [
        "Home" => "index.md",
        "User guide" => Any[
            "Tutorial" => "guide/tutorial.md",
            "Cookbook" => "guide/cookbook.md",
            "Examples" => "guide/examples.md",
            "Reading the report" => "guide/report.md",
            "Files, formats and tags" => "guide/files.md",
            "Limits and troubleshooting" => "guide/troubleshooting.md",
        ],
        "Technical reference" => Any[
            "Overview and notation" => "reference/overview.md",
            "The wow model" => "reference/model.md",
            "Measuring wow" => "reference/measuring.md",
            "Correcting wow" => "reference/correcting.md",
            "Finding sides" => "reference/sides.md",
            "Protection against memory faults" => "reference/integrity.md",
            "Accuracy" => "reference/accuracy.md",
        ],
        "API reference" => Any[
            "Public functions" => "api.md",
            "Internals" => "internals.md",
        ],
        "References" => "references.md",
    ],
    checkdocs = :exports,
    # External links are checked only when asked, as they depend on other sites being up:
    # the CI job "Documentation links" sets DOCUMENTER_LINKCHECK=true.
    linkcheck = get(ENV, "DOCUMENTER_LINKCHECK", "false") == "true",
    # Not checked: the repo's files and the docs' own site, which may not hold a page until this
    # build is deployed, and sites that refuse automated requests (publishers and the US patent office).
    linkcheck_ignore = [r"^https://github\.com/TimG1964/WowFilter\.jl",
                        r"^https://TimG1964\.github\.io/WowFilter\.jl/",
                        r"^https://doi\.org/", r"^https://aes2\.org/",
                        r"^https://image-ppubs\.uspto\.gov/"],
)

deploydocs(
    repo = "github.com/TimG1964/WowFilter.jl.git",
    devbranch = "master",
    target = "build",
    versions = [
        "stable" => "v^",
        "dev" => "dev",
    ],
)
