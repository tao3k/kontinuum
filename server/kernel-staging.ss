;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Scheme MSL Staging Cache, Isolated 0-ULP Qualification & PSO Promotion
;;; (`server/kernel-staging.ss`):
;;;   Bridges `kernel/tile-pipeline/msl-staging.ss` with `runtime/evolution/engine.ss`
;;;   and `kontinuum-serve` startup / `/health` / `/metrics`.
;;;
;;;   Pipeline:
;;;     Scheme S-expr IR -> specialized MSL source -> `.cache/msl-staging/` CAS disk
;;;     cache (atomic write) -> `evolution-engine-admit!` (isolated OS subprocess
;;;     `kontinuum-metal-eval-worker` 0-ULP qualification + read-only integrity guard)
;;;     -> atomic live Metal PSO swap (`c-kont-metal-promote-certified-pso`).

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/kernel/tile-pipeline/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/tile-algebra
        :tao3k/kontinuum/runtime/evolution/engine
        :tao3k/kontinuum/server/serve-types)

(export stage-and-promote-model-kernels!
        stage-and-promote-27b-q2t-kernels!
        stage-server-kernels!
        staged-kernels-health-payload
        reset-staged-kernels-state!)

(def (gpu-kernel->staged-msl (gk : staged-gpu-kernel) (promotable? : :boolean))
  => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source '(typed-gpu-ast) promotable?)))

(def *staged-kernels-state* #f)

(def (reset-staged-kernels-state!) => :void
  (set! *staged-kernels-state* #f)
  (void))

(def (ensure-staging-cache-dir! (dir : :string)) => :boolean
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (unless (file-exists? dir)
        (create-directory* dir))
      #t)))

(def (write-cas-msl-artifact! (cache-dir : :string) (k : staged-msl-kernel))
  => :boolean
  (using (sk k :- staged-msl-kernel)
    (let* ((msl-path (string-append cache-dir "/" sk.cache-key ".msl"))
           (hit?     (file-exists? msl-path)))
      (unless hit?
        (when (ensure-staging-cache-dir! cache-dir)
          (let ((tmp (string-append msl-path ".tmp")))
            (with-catch
              (lambda (_e) (void))
              (lambda ()
                (call-with-output-file tmp (lambda (p) (display sk.msl-source p)))
                (rename-file tmp msl-path))))))
      hit?)))

(def (write-cas-receipt! (cache-dir : :string) (k : staged-msl-kernel)
                         (status : :string) (base-us : :integer) (cand-us : :integer))
  => :void
  (using (sk k :- staged-msl-kernel)
    (when (ensure-staging-cache-dir! cache-dir)
      (let* ((rcpt-path (string-append cache-dir "/" sk.cache-key ".receipt"))
             (tmp       (string-append rcpt-path ".tmp")))
        (with-catch
          (lambda (_e) (void))
          (lambda ()
            (call-with-output-file tmp
              (lambda (p)
                (display "op=" p) (display sk.op p) (newline p)
                (display "fn=" p) (display sk.fn-name p) (newline p)
                (display "digest=" p) (display sk.digest-hex p) (newline p)
                (display "status=" p) (display status p) (newline p)
                (display "baseline_us=" p) (display base-us p) (newline p)
                (display "candidate_us=" p) (display cand-us p) (newline p)))
            (rename-file tmp rcpt-path)))))))

(def (stage-and-promote-model-kernels! engine
                                       model
                                       (evo-engine : evolution-engine)
                                       (enable-promote? : :boolean := #t)
                                       (cache-dir : :string := ".cache/msl-staging"))
  (let* ((backend    (c-kont-engine-backend-name engine))
         (is-metal?  (string=? backend "metal"))
         (hidden-dim (c-kont-model-hidden-dim model))
         (head-dim   (c-kont-model-head-dim model))
         (state-kind (c-kont-model-state-kind model))
         (n-heads    (if (fx= state-kind 0) 8 0))
         (suite      (let* ((base (stage-msl-suite-for-model hidden-dim n-heads state-kind head-dim))
                            (with-q4 (if (and (fx>= hidden-dim 64) (fx= (fxmodulo hidden-dim 64) 0))
                                       (append base
                                               (list (compose-msl-tile-kernel
                                                       'q4_0 'amx-8x64 'identity 'apple8-m2pro hidden-dim #t)))
                                       base)))
                       (if (and (fx= state-kind 2)
                                (fx>= hidden-dim 128)
                                (fx= (fxmodulo hidden-dim 128) 0))
                         (append with-q4
                                 (list (gpu-kernel->staged-msl
                                         (stage-gpu-q2t-gemm-bm-0ulp 'apple8-m2pro 8 hidden-dim) #t)
                                       (gpu-kernel->staged-msl
                                         (stage-gpu-q2t-fused-swiglu-bm-0ulp 'apple8-m2pro 8 hidden-dim) #t)
                                       (gpu-kernel->staged-msl
                                         (stage-gpu-ptq1-gemm-bm-0ulp 'apple8-m2pro 8 hidden-dim) #f)
                                       (gpu-kernel->staged-msl
                                         (stage-gpu-ptq1-fused-swiglu-bm-0ulp 'apple8-m2pro 8 hidden-dim) #f)))
                         with-q4)))
         (p1         (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
         (promoted   0)
         (rejected   0)
         (cache-hits 0)
         (receipts   '()))
    (for-each
      (lambda (k)
        (using (sk k :- staged-msl-kernel)
          (let ((hit? (write-cas-msl-artifact! cache-dir sk)))
            (when hit? (set! cache-hits (fx+ cache-hits 1)))
            (if (and enable-promote? is-metal? sk.promotable?)
              (let* ((ep-snap (evolution-engine-epoch-snapshot evo-engine))
                     (cur-ep  (or (hash-get ep-snap "epoch_id") 1))
                     (req     (hash ("artifact_sha256" (string-append "staged-" sk.cache-key))
                                    ("expected_epoch" cur-ep)
                                    ("trust_domain" "native-prod")
                                    ("certified" #t)
                                    ("producer_digest" p1)
                                    ("kv_root" (hash ("producer_digest" p1)
                                                     ("token_count" 4096)
                                                     ("readable" #t)))
                                    ("eval_op" sk.op)
                                    ("eval_dim" sk.dim)
                                    ("eval_batch" 8)
                                    ("eval_timeout_s" 20)
                                    ("msl_source" sk.msl-source)
                                    ("msl_fn_name" sk.fn-name)))
                     (res     (evolution-engine-admit! evo-engine req))
                     (prom?   (eq? (hash-get res "metal_pso_promoted") #t))
                     (mq      (hash-get res "metal_qualification"))
                     (comp-us (if (hash-table? mq) (or (hash-get mq "compile_us") 0) 0))
                     (base-us (if (hash-table? mq) (or (hash-get mq "baseline_us") 0) 0))
                     (cand-us (if (hash-table? mq) (or (hash-get mq "candidate_us") 0) 0))
                     (st-str  (or (hash-get res "status") "unknown")))
                (if prom?
                  (set! promoted (fx+ promoted 1))
                  (set! rejected (fx+ rejected 1)))
                (write-cas-receipt! cache-dir sk st-str base-us cand-us)
                (set! receipts
                  (cons (hash ("op" sk.op)
                              ("fn" sk.fn-name)
                              ("dim" sk.dim)
                              ("digest" sk.digest-hex)
                              ("cache_hit" hit?)
                              ("promoted" prom?)
                              ("status" st-str)
                              ("compile_us" comp-us)
                              ("baseline_us" base-us)
                              ("candidate_us" cand-us))
                        receipts)))
              (set! receipts
                (cons (hash ("op" sk.op)
                            ("fn" sk.fn-name)
                            ("dim" sk.dim)
                            ("digest" sk.digest-hex)
                            ("cache_hit" hit?)
                            ("promoted" #f)
                            ("status" (if sk.promotable? "synthesized-standby" "synthesized-artifact"))
                            ("compile_us" 0)
                            ("baseline_us" 0)
                            ("candidate_us" 0))
                      receipts))))))
      suite)
    (let ((summary (hash ("enabled" (and enable-promote? is-metal?))
                         ("backend" backend)
                         ("cache_dir" cache-dir)
                         ("synthesized" (length suite))
                         ("promoted" promoted)
                         ("rejected" rejected)
                         ("cache_hits" cache-hits)
                         ("algebraic_tile_combinations"
                          (fx* (length +tile-dequant-axes+)
                               (fx* (length +tile-accum-axes+)
                                    (length +tile-epilogue-axes+))))
                         ("metal_pso_generation" (c-kont-metal-pso-generation))
                         ("kernels" (reverse receipts)))))
      (set! *staged-kernels-state* summary)
      summary)))

;;; Stage, CAS-cache, subprocess-qualify, and atomically promote Typed-AST 27B
;;; Split-SoA Q2T kernels (`q2t_gemm_bm_0ulp` + `q2t_fused_swiglu_bm_0ulp`).
(def (stage-and-promote-27b-q2t-kernels! (evo-engine : evolution-engine)
                                         (k-dim : :fixnum := 5120)
                                         (bm : :fixnum := 8)
                                         (cache-dir : :string := ".cache/msl-staging"))
  (let* ((is-metal?  (fx= (c-kont-backend-available "metal") 1))
         (suite      (list (gpu-kernel->staged-msl
                             (stage-gpu-q2t-gemm-bm-0ulp 'apple8-m2pro bm k-dim) #t)
                           (gpu-kernel->staged-msl
                             (stage-gpu-q2t-fused-swiglu-bm-0ulp 'apple8-m2pro bm k-dim) #t)))
         (p1         (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
         (promoted   0)
         (rejected   0)
         (receipts   '()))
    (for-each
      (lambda (k)
        (using (sk k :- staged-msl-kernel)
          (let ((hit? (write-cas-msl-artifact! cache-dir sk)))
            (if is-metal?
              (let* ((ep-snap (evolution-engine-epoch-snapshot evo-engine))
                     (cur-ep  (or (hash-get ep-snap "epoch_id") 1))
                     (req     (hash ("artifact_sha256" (string-append "staged-" sk.cache-key))
                                    ("expected_epoch" cur-ep)
                                    ("trust_domain" "native-prod")
                                    ("certified" #t)
                                    ("producer_digest" p1)
                                    ("kv_root" (hash ("producer_digest" p1)
                                                     ("token_count" 4096)
                                                     ("readable" #t)))
                                    ("eval_op" sk.op)
                                    ("eval_dim" sk.dim)
                                    ("eval_batch" bm)
                                    ("eval_timeout_s" 20)
                                    ("msl_source" sk.msl-source)
                                    ("msl_fn_name" sk.fn-name)))
                     (res     (evolution-engine-admit! evo-engine req))
                     (prom?   (eq? (hash-get res "metal_pso_promoted") #t))
                     (st-str  (or (hash-get res "status") "unknown")))
                (if prom?
                  (set! promoted (fx+ promoted 1))
                  (set! rejected (fx+ rejected 1)))
                (set! receipts
                  (cons (hash ("op" sk.op) ("fn" sk.fn-name) ("dim" sk.dim)
                              ("cache_hit" hit?) ("promoted" prom?) ("status" st-str))
                        receipts)))
              (set! receipts
                (cons (hash ("op" sk.op) ("fn" sk.fn-name) ("dim" sk.dim)
                            ("cache_hit" hit?) ("promoted" #f) ("status" "synthesized-standby"))
                      receipts))))))
      suite)
    (hash ("enabled" is-metal?)
          ("synthesized" (length suite))
          ("promoted" promoted)
          ("rejected" rejected)
          ("metal_pso_generation" (c-kont-metal-pso-generation))
          ("kernels" (reverse receipts)))))

;;; Server startup hook controlled by `KONTINUUM_STAGE_MSL` ("1" activates live
;;; isolated subprocess 0-ULP qualification + atomic PSO promotion; "0" synthesizes
;;; standby metadata only so genesis `metal_pso_generation == 0` stays preserved).
(def (stage-server-kernels! (st : server-state) (evo-engine : evolution-engine))
  (using (s st :- server-state)
    (let* ((env-on  (getenv "KONTINUUM_STAGE_MSL" "0"))
           (enable? (or (string=? env-on "1") (string=? env-on "true")))
           (cdir    (getenv "KONTINUUM_MSL_STAGE_CACHE" ".cache/msl-staging")))
      (stage-and-promote-model-kernels! s.engine s.model evo-engine enable? cdir))))

(def (staged-kernels-health-payload)
  (or *staged-kernels-state*
      (hash ("enabled" #f)
            ("synthesized" 0)
            ("promoted" 0)
            ("rejected" 0)
            ("cache_hits" 0)
            ("metal_pso_generation" (c-kont-metal-pso-generation))
            ("kernels" '()))))
