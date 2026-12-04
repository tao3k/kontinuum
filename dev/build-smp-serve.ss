#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official Gerbil v0.19 `:std/make` incremental build driver for True-SMP
;;; FFI modules, runtime/compiler/server libraries, and `kontinuum-serve`
;;; executable (ADR-0021 Stage 21C — zero hand-rolled incremental shell logic).

(import :std/make
        (only-in :gerbil/expander current-expander-compiling?)
        (only-in :gerbil/compiler compile-module execute-pending-compile-jobs!))

;;; BUILD-SPEED ARCHITECTURAL GUARD (Lever E):
;;; Reject any `server/**/*.ss` or `bin/kontinuum-serve.ss` importing the
;;; umbrella `:tao3k/kontinuum/csrc/ffi` facade. Callers MUST import only the
;;; minimal domain FFI modules (`ffi-platform`, `ffi-arena`, `ffi-model-props`,
;;; `ffi-engine`, `ffi-looped`, `ffi-verify`) so editing one FFI domain never
;;; triggers a 45-module server rebuild cascade.
(def (%strip-scheme-comment (line : :string)) => :string
  (let ((n (string-length line)))
    (let lp ((i 0) (in-str? #f) (esc? #f))
      (cond
       ((>= i n) line)
       (esc? (lp (+ i 1) in-str? #f))
       ((and in-str? (char=? (string-ref line i) #\\)) (lp (+ i 1) #t #t))
       ((char=? (string-ref line i) #\") (lp (+ i 1) (not in-str?) #f))
       ((and (not in-str?) (char=? (string-ref line i) #\;)) (substring line 0 i))
       (else (lp (+ i 1) in-str? #f))))))

(def (%file-imports-umbrella-ffi? (path : :string)) => :boolean
  (let ((needle ":tao3k/kontinuum/csrc/ffi")
        (nlen   25))
    (call-with-input-file path
      (lambda (p)
        (let lp ()
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              #f
              (let* ((code (%strip-scheme-comment ln))
                     (len  (string-length code)))
                (let scan ((i 0))
                  (if (> (+ i nlen) len)
                    (lp)
                    (if (and (string=? (substring code i (+ i nlen)) needle)
                             (or (= (+ i nlen) len)
                                 (let ((ch (string-ref code (+ i nlen))))
                                   (or (char-whitespace? ch) (char=? ch #\))))))
                      #t
                      (scan (+ i 1)))))))))))))

(def (%collect-ss-files (dir : :string)) => :list
  (if (not (file-exists? dir))
    '()
    (let lp ((entries (directory-files dir)) (acc '()))
      (if (null? entries)
        (reverse acc)
        (let* ((name (car entries))
               (full (string-append dir "/" name)))
          (cond
           ((eq? (file-type full) 'directory)
            (lp (cdr entries) (append (reverse (%collect-ss-files full)) acc)))
           ((and (> (string-length name) 3)
                 (string=? (substring name (- (string-length name) 3) (string-length name)) ".ss"))
            (lp (cdr entries) (cons full acc)))
           (else (lp (cdr entries) acc))))))))

(def (assert-no-server-umbrella-ffi-imports! (srcdir : :string) (lib-mods : :list)) => :void
  (let* ((seen    (make-hash-table))
         (targets '()))
    (def (add-target! p)
      (when (and (file-exists? p) (not (hash-get seen p)))
        (hash-put! seen p #t)
        (set! targets (cons p targets))))
    (for-each add-target! (%collect-ss-files (string-append srcdir "/server")))
    (for-each (lambda (m) (add-target! (string-append srcdir "/" m ".ss"))) lib-mods)
    (add-target! (string-append srcdir "/bin/kontinuum-serve.ss"))
    (let ((bad (filter %file-imports-umbrella-ffi? (reverse targets))))
      (unless (null? bad)
        (error "BUILD CONTRACT VIOLATION (Lever E): server/bin and +server-lib-modules+ MUST NOT import umbrella :tao3k/kontinuum/csrc/ffi — import minimal domain FFI modules (ffi-platform / ffi-arena / ffi-model-props / ffi-engine / ffi-looped / ffi-verify) instead"
               bad))))
  (void))

(def +ffi-modules+
  '("compiler/abi/spec-tables"
    "csrc/ffi-syntax"
    "csrc/ffi-platform"
    "csrc/ffi-arena"
    "csrc/ffi-model-props"
    "csrc/ffi-engine"
    "csrc/ffi-looped"
    "csrc/ffi-verify"
    "csrc/ffi"))

(def +server-lib-modules+
  '("runtime/concurrency/atomic"
    "runtime/concurrency/control"
    "runtime/concurrency/nursery"
    "runtime/evolution/atomic"
    "runtime/temporal-causality/store"
    "runtime/evidence/store"
    "runtime/evolution/engine"
    "kernel/tile-schedule/funcs"
    "kernel/tile-schedule/online-solver"
    "compiler/abi/c/tree"
    "compiler/abi/c/audit"
    "compiler/abi/c-ast"
    "compiler/abi/gpu-dsl"
    "kernel/tile-pipeline/msl-staging-core"
    "kernel/tile-pipeline/msl-staging-fwht"
    "kernel/tile-pipeline/msl-staging"
    "kernel/tile-pipeline/cross-backend-ast"
    "kernel/tile-pipeline/tile-algebra"
    "kernel/tile-pipeline/ssm-ast"
    "kernel/tile-pipeline/qwen35-ops-ast"
    "kernel/tile-pipeline/ptq1-amx-ast"
    "kernel/tile-pipeline/ptq1-s18-roofline-ast"
    "kernel/tile-pipeline/ptq1-fast-ast"
    "kernel/tile-pipeline/ptq1-strict-ast"
    "kernel/tile-pipeline/ptq1-b1-fast-ast"
    "kernel/tile-pipeline/ptq1-alg-ast"
    "kernel/tile-pipeline/ptq1-amx-bk128-ast"
    "kernel/tile-pipeline/looped-depth-ast"
    "kernel/tile-pipeline/hybrid-ssm-ast"
    "kernel/tile-pipeline/hybrid-ssm-27b-ast"
    "kernel/tile-pipeline/q2t-bm8-ast"
    "kernel/tile-pipeline/shader-bundle-core"
    "kernel/tile-pipeline/shader-bundles-ptq1"
    "kernel/tile-pipeline/gemm-core-ast"
    "kernel/tile-pipeline/f16-gemm-ast"
    "kernel/tile-pipeline/decode-fast-ast"
    "kernel/tile-pipeline/p3b-decode-ast"
    "kernel/tile-pipeline/q2t-core-ast"
    "kernel/tile-pipeline/q2t-core-amx-ast"
    "kernel/tile-pipeline/spec-tree-ast"
    "kernel/tile-pipeline/p3c-decode-bw-ast"
    "kernel/tile-pipeline/shader-bundles-core"
    "kernel/tile-pipeline/attn-core-ast"
    "kernel/tile-pipeline/flash-gqa-ast"
    "kernel/tile-pipeline/lineage-gqa-ast"
    "kernel/tile-pipeline/flash-gqa-d256-ast"
    "kernel/tile-pipeline/lineage-gqa-d256-ast"
    "kernel/tile-pipeline/shader-bundles-attn"
    "kernel/tile-pipeline/dequant-traits-ast"
    "kernel/tile-pipeline/quant-ext-ast"
    "kernel/tile-pipeline/fused-ext-ast"
    "kernel/tile-pipeline/fused-p3-ast"
    "kernel/tile-pipeline/shader-bundles-quant"
    "kernel/tile-pipeline/mla-moe-ast"
    "kernel/tile-pipeline/moe-router-ast"
    "kernel/tile-pipeline/mla-amx-ast"
    "kernel/tile-pipeline/moe-fused-ast"
    "kernel/tile-pipeline/shader-bundles-mla"
    "kernel/tile-pipeline/shader-bundles"
    "compiler/c4-graph-kv/core"
    "compiler/c4-graph-kv/ascent-live"
    "compiler/c4-graph-kv/agent-shield"
    "compiler/graph-ir/dag-flags"
    "compiler/graph-ir/dag-lowerer"
    "compiler/graph-ir/plan-bytecode"
    "compiler/contract-decoder/plan-validator"
    "compiler/contract-decoder/regex-ast"
    "compiler/contract-decoder/dfa-compiler"
    "compiler/contract-decoder/tool-call-compiler"
    "compiler/program-ir/core"
    "compiler/ascent-scheduler/admission"
    "profiles/inference-profiles/concurrency-core"
    "profiles/inference-profiles/profile-records"
    "profiles/inference-profiles/kernel-profile"
    "profiles/platforms/macos-apple-silicon"
    "profiles/platforms/cuda-nvidia"
    "profiles/inference-profiles/runtime-core"
    "models/profile/binding-core"
    "models/looped-depth/oracles"
    "models/oracles/core-spec-sampler-oracles"
    "models/oracles/core-oracles"
    "models/oracles/spec-and-looped-oracles"
    "models/oracles/spec-batch-oracles"
    "models/oracles/tokenizer-and-q2t-oracles"
    "models/oracles/container-and-lineage-oracles"
    "models/oracles/frontier-tier3-and-cuda-oracles"
    "models/oracles/dfa-and-lineage-mla-oracles"
    "server/smp-pool"
    "server/effect-handlers"
    "server/smp-executor"
    "server/smp-prep-batch"
    "server/smp-prep"
    "server/smp-quant"
    "server/route-contract"
    "server/http-json"
    "server/sampler-config"
    "server/fact-store"
    "server/plan-repair"
    "server/kv-scope"
    "server/graph-kv-serve"
    "server/agent-context-shield"
    "server/checkpoint-protocol"
    "server/serve-types"
    "server/kv-disk-store"
    "server/kv-slice-worker"
    "server/kv-offload"
    "server/kv-tiering"
    "server/memory-governor"
    "server/layer-slice-continuation"
    "server/lineage-pool"
    "server/prompt-prefix-cache"
    "server/spec-pipeline"
    "server/spec-tree-actors"
    "server/draft-provider"
    "server/external-draft"
    "server/self-spec"
    "server/dfa-tools"
    "server/multi-choice"
    "server/hw-calibration"
    "server/runtime-profile"
    "server/online-profile-tuner"
    "server/dag-compiler"
    "server/kernel-staging"
    "server/mode-selector"
    "server/smp-spec-verify"
    "server/moe-strata-cache"
    "server/dual-slot-pipeline"
    "server/pareto-kdt-governor"
    "server/self-spec-coalesced"
    "server/spec-batch"
    "server/prefill-coalescer"
    "server/causal-dispatch"
    "server/online-cut-policy"
    "server/rollback-engine"
    "server/actor-protocol/semantic-repair-actor"
    "server/program-verifiers"
    "server/continuation-vm-spec"
    "server/continuation-vm-prefill"
    "server/continuation-vm-branches"
    "server/continuation-vm"
    "server/metrics-routes"
    "server/actor-protocol/portable-checkpoint-actor"
    "server/actor-protocol/tree-repair-actor"
    "server/scheduler-core"
    "server/actor-protocol/ensemble-host"
    "server/actor-protocol/epoch-ledger"
    "server/actor-protocol/engine-actor"
    "server/actor-protocol/cluster-router"
    "server/actor-protocol/serve-ensemble"))

;;; INCREMENTAL DIRTY-CLOSURE PRE-FILTER (Lever E):
;;; `:std/make` calls `(import/mx file)` serially on every module in `buildspec`
;;; even when 0–2 modules changed, spending 45+ seconds expanding 115 untouched
;;; `.ss` files on every incremental invocation. Computing the exact transitive
;;; dirty closure from lightweight `(import ...)`/`(include ...)` header reads
;;; and on-disk `.ssi`/`.bundle-obj/*.o`/`libgerbil-bundle.o1` timestamps cuts
;;; no-op builds from ~46s to < 0.5s and narrow FFI/server edits from ~95s to
;;; < 10s, while still delegating every dirty module + bundle link to official
;;; `:std/make`. Set `KONTINUUM_BUILD_FULL_SCAN=1` to bypass and scan all specs.
(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def (%str-suffix? (sfx : :string) (s : :string)) => :boolean
  (let ((sl (string-length sfx))
        (n  (string-length s)))
    (and (>= n sl)
         (string=? (substring s (- n sl) n) sfx))))

(def (%file-mtime (p : :string))
  (and (file-exists? p)
       (time->seconds (file-info-last-modification-time (file-info p)))))

(def (%strip-ss-ext (s : :string)) => :string
  (if (%str-suffix? ".ss" s)
    (substring s 0 (- (string-length s) 3))
    s))

(def (%normalize-local-dep (ref : :string) (src-dir : :string) (norm-srcdir : :string))
  (let* ((full (with-catch (lambda (_) #f)
                 (lambda () (path-normalize (path-expand ref src-dir)))))
         (pfx  (if (%str-suffix? "/" norm-srcdir)
                 norm-srcdir
                 (string-append norm-srcdir "/"))))
    (and full
         (%str-prefix? pfx full)
         (%strip-ss-ext (substring full (string-length pfx) (string-length full))))))

(def (%read-module-deps (src-path : :string) (norm-srcdir : :string))
  ;; Returns (values local-mods external-mods include-files parse-ok?)
  (let ((local-mods '())
        (ext-mods   '())
        (includes   '())
        (src-dir    (path-directory src-path))
        (pkg-pfx    ":tao3k/kontinuum/"))
    (def (record-import! datum)
      (cond
       ((symbol? datum)
        (let ((txt (symbol->string datum)))
          (cond
           ((%str-prefix? pkg-pfx txt)
            (set! local-mods (cons (%strip-ss-ext (substring txt (string-length pkg-pfx) (string-length txt)))
                                   local-mods)))
           ((and (> (string-length txt) 1)
                 (char=? (string-ref txt 0) #\:))
            (set! ext-mods (cons (substring txt 1 (string-length txt)) ext-mods))))))
       ((string? datum)
        (let ((loc (%normalize-local-dep datum src-dir norm-srcdir)))
          (when loc
            (set! local-mods (cons loc local-mods)))))
       ((pair? datum)
        (for-each record-import! datum))))
    (def (walk-form! form)
      (when (pair? form)
        (case (car form)
          ((import)
           (for-each record-import! (cdr form)))
          ((include)
           (when (and (pair? (cdr form)) (string? (cadr form)))
             (set! includes (cons (path-expand (cadr form) src-dir) includes))))
          ((begin)
           (for-each walk-form! (cdr form)))
          ((cond-expand)
           (for-each (lambda (branch)
                       (when (pair? branch)
                         (for-each walk-form! (cdr branch))))
                     (cdr form))))))
    (let ((ok?
           (with-catch
             (lambda (_) #f)
             (lambda ()
               (call-with-input-file src-path
                 (lambda (p)
                   (let lp ()
                     (let ((form (read p)))
                       (unless (eof-object? form)
                         (walk-form! form)
                         (lp))))))
               #t))))
      (values local-mods ext-mods includes ok?))))

(def (%latest-compiled-object-mtime (base : :string))
  (let lp ((n 1) (last-p #f))
    (let ((cand (string-append base ".o" (number->string n))))
      (if (file-exists? cand)
        (lp (+ n 1) cand)
        (and last-p (%file-mtime last-p))))))

(def (%module-outputs-status (mod : :string) (libdir : :string) (bundle-t : :t))
  ;; Returns 'ready | 'bundle-stale | 'dirty
  (let* ((ssi-dir   (path-directory (string-append libdir "/tao3k/kontinuum/" mod ".ssi")))
         (stem      (let ((slash (let lp ((i (- (string-length mod) 1)))
                                   (cond ((< i 0) -1)
                                         ((char=? (string-ref mod i) #\/) i)
                                         (else (lp (- i 1)))))))
                      (if (< slash 0) mod (substring mod (+ slash 1) (string-length mod)))))
         (phase-pfx (string-append stem "~"))
         (stage-dir (path-directory (string-append libdir "/.bundle-obj/tao3k/kontinuum/" mod ".o"))))
    (if (not (file-exists? ssi-dir))
      'dirty
      (let ((entries (directory-files ssi-dir))
            (need-bundle? #f))
        (let lp ((rest entries))
          (if (null? rest)
            (if need-bundle? 'bundle-stale 'ready)
            (let ((name (car rest)))
              (if (and (%str-prefix? phase-pfx name)
                       (%str-suffix? ".scm" name))
                (let* ((scm-path (string-append ssi-dir "/" name))
                       (scm-t    (%file-mtime scm-path))
                       (base     (substring name 0 (- (string-length name) 4)))
                       (stage-o  (string-append stage-dir "/" base ".o"))
                       (stage-t  (%file-mtime stage-o))
                       (disk-t   (%latest-compiled-object-mtime (string-append ssi-dir "/" base))))
                  (cond
                   ((and scm-t disk-t (>= disk-t scm-t))
                    ;; Fresh per-module disk `.oN` override takes runtime precedence over bundle.
                    (lp (cdr rest)))
                   ((and scm-t stage-t (>= stage-t scm-t))
                    ;; Served from `libgerbil-bundle.o1`: bundle must exist and be >= stage-t.
                    (when (or (not bundle-t) (> stage-t bundle-t))
                      (set! need-bundle? #t))
                    (lp (cdr rest)))
                   (else 'dirty)))
                (lp (cdr rest))))))))))

(def (%external-ssi-newer? (ext : :string) (load-dirs : :list) (ssi-t : :real)) => :boolean
  (let lp ((dirs load-dirs))
    (if (null? dirs)
      #f
      (let* ((cand (string-append (car dirs) "/" ext ".ssi"))
             (mt   (%file-mtime cand)))
        (if mt
          (> mt ssi-t)
          (lp (cdr dirs)))))))

(def (%compute-dirty-modules (mods : :list) (srcdir : :string) (libdir : :string))
  ;; Returns (values dirty-table bundle-needs-link? max-ssi-t)
  (let* ((norm-srcdir (path-normalize (path-expand srcdir)))
         (bundle-path (string-append libdir "/libgerbil-bundle.o1"))
         (bundle-t    (%file-mtime bundle-path))
         (load-dirs   (let ((lp (getenv "GERBIL_LOADPATH" "")))
                        (filter (lambda (d) (and (> (string-length d) 0) (file-exists? d)))
                                (string-split lp #\:))))
         (mod-set     (make-hash-table))
         (deps-tbl    (make-hash-table))
         (ssi-t-tbl   (make-hash-table))
         (dirty       (make-hash-table))
         (bundle-stale? (not bundle-t))
         (max-ssi-t   0.0))
    (for-each (lambda (m) (hash-put! mod-set m #t)) mods)
    ;; Pass 1: local mtime, outputs completeness, includes, and external `.ssi` checks.
    (for-each
      (lambda (m)
        (let* ((src   (string-append norm-srcdir "/" m ".ss"))
               (ssi   (string-append libdir "/tao3k/kontinuum/" m ".ssi"))
               (src-t (%file-mtime src))
               (ssi-t (%file-mtime ssi))
               (ost   (if ssi-t (%module-outputs-status m libdir bundle-t) 'dirty)))
          (when ssi-t
            (hash-put! ssi-t-tbl m ssi-t)
            (when (> ssi-t max-ssi-t)
              (set! max-ssi-t ssi-t)))
          (when (eq? ost 'bundle-stale)
            (set! bundle-stale? #t))
          (let-values (((loc-deps ext-deps incs ok?) (%read-module-deps src norm-srcdir)))
            (hash-put! deps-tbl m loc-deps)
            (when (or (not ok?)
                      (not src-t)
                      (not ssi-t)
                      (> src-t ssi-t)
                      (eq? ost 'dirty)
                      (ormap (lambda (inc)
                               (let ((it (%file-mtime inc)))
                                 (or (not it) (> it ssi-t))))
                             incs)
                      (ormap (lambda (ext) (%external-ssi-newer? ext load-dirs ssi-t))
                             ext-deps))
              (hash-put! dirty m #t)))))
      mods)
    ;; Pass 2: fixed-point forward propagation through the local dependency DAG.
    (let propagate ()
      (let ((changed? #f))
        (for-each
          (lambda (m)
            (unless (hash-get dirty m)
              (let ((m-t (hash-get ssi-t-tbl m)))
                (for-each
                  (lambda (d)
                    (unless (hash-get dirty m)
                      (cond
                       ((hash-get dirty d)
                        (hash-put! dirty m #t)
                        (set! changed? #t))
                       ((hash-get mod-set d)
                        (let ((d-t (hash-get ssi-t-tbl d)))
                          (when (or (not d-t) (not m-t) (> d-t m-t))
                            (hash-put! dirty m #t)
                            (set! changed? #t))))
                       (else
                        ;; Local module outside `mods` (e.g. auxiliary `.ss` imported directly)
                        (let ((ds-t (%file-mtime (string-append norm-srcdir "/" d ".ss"))))
                          (when (and ds-t (or (not m-t) (> ds-t m-t)))
                            (hash-put! dirty m #t)
                            (set! changed? #t)))))))
                  (or (hash-get deps-tbl m) '())))))
          mods)
        (when changed? (propagate))))
    (values dirty bundle-stale? max-ssi-t)))

(def (%compile-disk-overrides! (dirty-ffi : :list) (dirty-libs : :list)
                               (srcdir : :string) (libdir : :string)
                               (cc-opts : :string) (ld-opts : :string)
                               (optimize? : :boolean) (debug : :t)
                               (verbose? : :boolean) (parallel? : :boolean))
  ;; Fast inner-loop dev path (Lever E): compile 1..16 dirty modules directly to
  ;; per-module `.o1`/`.oN` disk overrides alongside `libgerbil-bundle.o1`,
  ;; avoiding the 35-90s monolithic 50MB shared-bundle relink on every small edit.
  ;; Gerbil-SMP's runtime loader automatically serves newer disk `.oN` images
  ;; ahead of `libgerbil-bundle.o1`; `just build-serve` (or KONTINUUM_BUILD_REBUNDLE=1)
  ;; cleans overrides and relinks `libgerbil-bundle.o1` for production/E2E.
  (parameterize ((current-directory srcdir)
                 (current-expander-compiling? #t))
    (add-load-path! srcdir)
    (let ((compile-one
           (lambda (m extra-gsc)
             (displayln "... compile " m)
             (let ((srcpath (path-expand (string-append m ".ss") srcdir)))
               (compile-module
                srcpath
                [invoke-gsc: #t
                 target: 'C
                 keep-scm: #f
                 output-dir: libdir
                 optimize: optimize?
                 debug: debug
                 generate-ssxi: #t
                 verbose: verbose?
                 parallel: parallel?
                 gsc-options: extra-gsc])))))
      (for-each (lambda (m) (compile-one m `("-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
                dirty-ffi)
      (for-each (lambda (m) (compile-one m `("-cc-options" ,cc-opts)))
                dirty-libs))
    (when parallel?
      (execute-pending-compile-jobs!))))

(def (main . args)
  (let* ((mode        (cond
                        ((and (pair? args) (string=? (car args) "--ffi-only"))  'ffi)
                        ((and (pair? args) (string=? (car args) "--libs-only")) 'libs)
                        (else 'serve)))
         ;; BUILD CONTRACT: Full `exe:` builds (`mode == 'serve`) MUST keep
         ;; `parallelize: #t` (separate parallel `.c -> .o` compilation via
         ;; `compile-executable-module/separate`). Setting
         ;; `KONTINUUM_BUILD_PARALLEL=0` on `exe:` falls back to a monolithic
         ;; single-file `gsc -exe` C compile that stalls for 5+ minutes.
         ;; To diagnose link/compile failures, use `KONTINUUM_BUILD_DEBUG=1` or
         ;; `KONTINUUM_BUILD_VERBOSE=1` (or `just build-serve-debug`), which
         ;; keeps parallel compilation enabled while surfacing full diagnostics.
         (parallel?   (not (equal? (getenv "KONTINUUM_BUILD_PARALLEL" "1") "0")))
         (debug?      (equal? (getenv "KONTINUUM_BUILD_DEBUG" "0") "1"))
         (verbose?    (or debug? (equal? (getenv "KONTINUUM_BUILD_VERBOSE" "0") "1")))
         (full-scan?  (equal? (getenv "KONTINUUM_BUILD_FULL_SCAN" "0") "1"))
         (_           (when (and (eq? mode 'serve) (not parallel?))
                        (error "BUILD CONTRACT VIOLATION: KONTINUUM_BUILD_PARALLEL=0 is forbidden for exe builds (`kontinuum-serve`) because serial monolithic `gsc -exe` stalls for 5+ minutes. Use `KONTINUUM_BUILD_DEBUG=1` or `just build-serve-debug` to inspect linker/compiler steps while keeping parallel separate-object compilation enabled.")))
         (srcdir      (or (getenv "KONTINUUM_SRCDIR" #f) "."))
         (_guard      (unless (eq? mode 'ffi)
                        (assert-no-server-umbrella-ffi-imports! srcdir +server-lib-modules+)))
         (libdir      (or (getenv "KONTINUUM_SMP_LIBDIR" #f) ".gerbil/smp-lib"))
         (bindir      (or (getenv "KONTINUUM_BINDIR" #f) ".gerbil/bin"))
         (deps-file   (or (getenv "KONTINUUM_SMP_BUILD_DEPS" #f)
                          (string-append libdir "/smp-serve-build-deps")))
         (runtime-dir (or (getenv "KONTINUUM_NATIVE_RUNTIME_DIR" #f) ".gerbil/runtime"))
         (cc-opts     (string-append "-I" srcdir "/csrc/include -D___SINGLE_HOST_LIMIT=512"))
         (ld-opts     (string-append "-L" runtime-dir " -lkontinuum_substrate"))
         ;; Emit -rpath once on the final executable only (never on library .ldd files,
         ;; and omit GERBIL_HOME/lib since gxc#gerbil-rpath already injects it — avoids
         ;; Apple ld64 `duplicate -rpath` warnings).
         (exe-ld-opts (string-append "-L" runtime-dir " -lkontinuum_substrate -Wl,-rpath," runtime-dir))
         (mk-ffi      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
         (mk-mod      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts)))
         (exe-spec    `(exe: "bin/kontinuum-serve"
                             bin: "kontinuum-serve"
                             "-cc-options" ,cc-opts
                             "-ld-options" ,exe-ld-opts))
         (all-mods    (if (eq? mode 'ffi)
                        +ffi-modules+
                        (append +ffi-modules+ +server-lib-modules+)))
         (full-spec   (case mode
                        ((ffi)  (map mk-ffi +ffi-modules+))
                        ((libs) (append (map mk-ffi +ffi-modules+)
                                        (map mk-mod +server-lib-modules+)))
                        (else   (append (map mk-ffi +ffi-modules+)
                                        (map mk-mod +server-lib-modules+)
                                        (list exe-spec))))))
    (if full-scan?
      (make full-spec
            srcdir: srcdir
            libdir: libdir
            bindir: bindir
            build-deps: deps-file
            optimize: (not debug?)
            debug: (if debug? 'src #f)
            verbose: verbose?
            parallelize: parallel?)
      (let-values (((dirty raw-bundle-stale? max-ssi-t) (%compute-dirty-modules all-mods srcdir libdir)))
        (let* ((bundle-stale? (and (not (eq? mode 'ffi)) raw-bundle-stale?))
               (dirty-ffi   (filter (lambda (m) (hash-get dirty m)) +ffi-modules+))
               (dirty-libs  (if (eq? mode 'ffi)
                              '()
                              (filter (lambda (m) (hash-get dirty m)) +server-lib-modules+)))
               (dirty-count (+ (length dirty-ffi) (length dirty-libs)))
               (rebundle?   (equal? (getenv "KONTINUUM_BUILD_REBUNDLE" "0") "1"))
               (bundle-ok?  (and (not bundle-stale?)
                                 (file-exists? (string-append libdir "/libgerbil-bundle.o1"))))
               (exe-stale?  (and (eq? mode 'serve)
                                 (let* ((bin-t    (%file-mtime (string-append bindir "/kontinuum-serve")))
                                        (entry-t  (%file-mtime (string-append srcdir "/bin/kontinuum-serve.ss")))
                                        (bundle-t (%file-mtime (string-append libdir "/libgerbil-bundle.o1"))))
                                   (or (> dirty-count 0)
                                       bundle-stale?
                                       (not bin-t)
                                       (> max-ssi-t bin-t)
                                       (and entry-t (> entry-t bin-t))
                                       (and bundle-t (> bundle-t bin-t))))))
               (target-spec (append (map mk-ffi dirty-ffi)
                                    (map mk-mod dirty-libs)
                                    (if exe-stale? (list exe-spec) '()))))
          (cond
           ((and (= dirty-count 0) (not bundle-stale?) (not exe-stale?))
            (displayln "[build-smp-serve] up-to-date (0/" (length all-mods) " modules dirty)"))
           ((and (= dirty-count 0) bundle-stale? (not exe-stale?))
            (displayln "[build-smp-serve] relinking shared bundle (0/" (length all-mods) " modules dirty)")
            (build-directory-bundle! libdir))
           ((and (eq? mode 'libs)
                 bundle-ok?
                 (not rebundle?)
                 (<= dirty-count 16))
            (let* ((dev-o0? (equal? (getenv "KONTINUUM_BUILD_DEV_O0" "0") "1"))
                   (dev-cc  (if dev-o0? (string-append "-O0 " cc-opts) cc-opts)))
              (displayln "[build-smp-serve] fast disk-override incremental build: "
                         dirty-count "/" (length all-mods) " modules (skipping 50MB bundle relink"
                         (if dev-o0? ", -O0 dev" "") ")")
              (%compile-disk-overrides! dirty-ffi dirty-libs srcdir libdir
                                        dev-cc ld-opts (and (not debug?) (not dev-o0?))
                                        (if debug? 'src #f) verbose? parallel?)))
           (else
            (displayln "[build-smp-serve] incremental dirty set: "
                       dirty-count "/" (length all-mods) " modules"
                       (if exe-stale? " + kontinuum-serve exe" ""))
            (make target-spec
                  srcdir: srcdir
                  libdir: libdir
                  bindir: bindir
                  build-deps: deps-file
                  optimize: (not debug?)
                  debug: (if debug? 'src #f)
                  verbose: verbose?
                  parallelize: parallel?))))))))
