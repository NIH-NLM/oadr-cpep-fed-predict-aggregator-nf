#!/usr/bin/env nextflow
/*
========================================================================================
  oadr-cpep-fed-predict-aggregator-nf  —  aggregate
========================================================================================
  Combine the per-site coefficient vectors / forests into the federated model.
  Provide the per-site files one of two ways:

    --sheet vectors.csv    a CSV with a `file` column, one path per row (best on
                           Lifebit / CloudOS — one short param; the long s3://… paths
                           live in the file, not the command line).
    --vectors 'a,b,c'      an explicit comma-separated list (handy for quick local runs).

  Either way each file is handed to the CLI as its own --vector (exactly like
  `oadr-cpep aggregate-vectors`). FedAvg / median / mean per method + union of forests;
  the from-/panel tags are derived from the files. The other aggregator operation is
  `consensus.nf`. Only fitted parameters are read — never subject-level data.
*/

nextflow.enable.dsl = 2

// Output directory — default set here in the entry script (not a nextflow.config params knob)
params.outdir = 'results'

include { aggregate_vectors_process } from './modules/oadr_cpep/aggregate_vectors.nf'

workflow {
    // Cells of the design file that name a per-site payload, by extension.
    def payload_ext = ['.json', '.csv', '.pkl']

    // The design file. CloudOS Federated Analysis writes it itself — one row per
    // distributed run (one per site), one column per Federated Data Output mapping
    // (e.g. *_ridge_iter*.json -> ridge) — and hands it over as the aggregated
    // workflow's only input. A hand-written sheet with a single `file` column is
    // the same shape with one column, so both are read the same way: take every
    // cell that names a payload. Non-file columns the platform may add (a run id,
    // a site label) are ignored by extension, never by position.
    // The Lifebit Platform passes it as --design_file.
    def design = params.sheet ?: params.input ?: params.design_file

    if (design) {
        files_ch = channel.fromPath(design, checkIfExists: true)
                          .splitCsv(header: true)
                          .flatMap { row ->
                              row.values()
                                 // one output pattern can match several files: the Lifebit Platform joins them with ';'
                                 .collectMany { v -> (v ?: '').toString().tokenize(';')*.trim() }
                                 .findAll { v -> v && payload_ext.any { e -> v.toLowerCase().endsWith(e) } }
                                 .collect { v -> file(v, checkIfExists: true) }
                          }
                          .ifEmpty { error "No .json/.csv/.pkl files in ${design}: check the Federated Data Output patterns (MISSING_FILE means a pattern matched nothing)" }
                          .collect()
    } else if (params.vectors) {
        def files = (params.vectors instanceof List ? params.vectors
                     : params.vectors.toString().tokenize(',')).collect { f -> f.toString().trim() }
        files_ch = channel.fromPath(files, checkIfExists: true).collect()
    } else {
        error "Provide --sheet / --input / --design_file <design CSV> or --vectors '<comma-separated files>'"
    }
    aggregate_vectors_process(files_ch)
}
