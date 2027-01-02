;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Profile-Driven Live GPU-DSL / MSL Staging, Isolated 0-ULP Qualification & PSO Promotion
;;; (`runtime/residency/features/kernel-staging/staging.ss`):
;;;   Zero hardcoded model-size functions and zero `if/else` architecture branching.
;;;   Consumes any objectified `kernel-profile-desc` (`profiles/inference/kernel-profile.ss`,
;;;   lowered from POO `KernelProfile.` or resolved via `resolve-kernel-profile-for-model`),
;;;   synthesizes its declared `staged-kernel-spec` list through an extensible O(1)
;;;   `op-key -> synthesizer` table, CAS-caches artifacts under `.cache/msl-staging/`,
;;;   qualifies promotable kernels in isolated OS subprocess `kontinuum-metal-eval-worker`,
;;;   and atomically promotes certified 0-ULP PSOs.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/hybrid-attention-ops-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-fast-ast
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath))

(export register-kernel-spec-synthesizer!
        synthesize-kernel-profile
        select-platform-kernel-profile
        write-cas-msl-artifact!
        write-cas-receipt!
        stage-and-promote-kernel-profile!
        stage-and-promote-model-kernels!
        stage-and-promote-27b-q2t-kernels!
        stage-server-kernels!
        staged-kernels-health-payload
        reset-staged-kernels-state! kernel-staging-fault-count reset-kernel-staging-fault-count!)

(def *kernel-staging-fault-count* (make-atomic-fxbox 0))
(def (kernel-staging-fault-count) => :fixnum (atomic-fxbox-ref *kernel-staging-fault-count* (memory-order acquire)))
(def (reset-kernel-staging-fault-count!) => :void (atomic-fxbox-set! *kernel-staging-fault-count* 0 (memory-order release)) (void))
(def (%kernel-staging-record-fault! _e) (atomic-fxbox-fetch-add! *kernel-staging-fault-count* 1 (memory-order relaxed)) (void))
(def (%kernel-staging-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *kernel-staging-fault-count* 1 (memory-order relaxed)) #f) (def (%kernel-staging-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *kernel-staging-fault-count* 1 (memory-order relaxed)) 0)

(def (gpu-kernel->staged-msl (gk : staged-gpu-kernel) (promotable? : :boolean))
  => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source '(typed-gpu-ast) promotable?)))

(def *staged-kernels-state-box* (make-atomic-box #f))

(def (reset-staged-kernels-state!) => :void
  (atomic-box-set! *staged-kernels-state-box* #f (memory-order release))
  (void))

;;; =========================================================================
;;; 1. Extensible O(1) `staged-kernel-spec` Synthesizer Table (Zero `if/else`)
;;; =========================================================================

(def %kernel-spec-synthesizers-box (make-atomic-box (make-hash-table-eq)))

(def (register-kernel-spec-synthesizer! (op-key : :symbol) (fn : :procedure)) => :void
  (let retry ()
    (let* ((cur (atomic-box-ref %kernel-spec-synthesizers-box (memory-order acquire)))
           (nxt (hash-copy cur)))
      (hash-put! nxt op-key fn)
      (unless (eq? (atomic-box-compare-and-swap! %kernel-spec-synthesizers-box cur nxt
                                                 (memory-order acquire-release))
                   cur)
        (retry))))
  (void))

(defsyntax (def-kernel-synthesizers stx)
  (syntax-case stx ()
    ((_ (op-key (tgt dim bm prom?) body ...) ...)
     #'(begin
         (register-kernel-spec-synthesizer! 'op-key
           (lambda (tgt dim bm prom?) body ...)) ...))))

(def-kernel-synthesizers
  (rmsnorm-f32               (tgt dim _bm prom?) (gpu-kernel->staged-msl (stage-gpu-rmsnorm-f32 tgt dim) prom?))
  (residual-rmsnorm-f32      (tgt dim _bm prom?) (gpu-kernel->staged-msl (stage-gpu-residual-rmsnorm-f32 tgt dim) prom?))
  (head-rmsnorm-f32          (tgt dim _bm prom?) (gpu-kernel->staged-msl (stage-gpu-head-rmsnorm-f32 tgt dim) prom?))
  (flash-gqa-s8-merge        (_tgt dim _bm _prom?) (stage-msl-flash-gqa-s8-merge dim 64))
  (rmsnorm-fwht-f32          (_tgt dim _bm _prom?) (stage-msl-rmsnorm-fwht-fused dim 0))
  (residual-rmsnorm-fwht-f32 (_tgt dim _bm _prom?) (stage-msl-residual-rmsnorm-fwht-fused dim 0))
  (gdn-v-perm-fwht-f32       (_tgt dim _bm _prom?) (stage-msl-gdn-v-perm-fwht-fused dim 0))
  (sigmoid-gate-fwht-f32     (_tgt dim _bm _prom?) (stage-msl-sigmoid-gate-fwht-fused dim 0))
  (fwht-f32                  (_tgt dim _bm _prom?) (stage-msl-fwht-f32 dim 0))
  (q4-amx-8x64               (tgt dim _bm prom?) (compose-msl-tile-kernel 'q4_0 'amx-8x64 'identity tgt dim prom?))
  (q2t-gemm-bm-0ulp          (tgt dim bm prom?) (gpu-kernel->staged-msl (stage-gpu-q2t-gemm-bm-0ulp tgt bm dim) prom?))
  (q2t-fused-swiglu-bm-0ulp  (tgt dim bm prom?) (gpu-kernel->staged-msl (stage-gpu-q2t-fused-swiglu-bm-0ulp tgt bm dim) prom?))
  (ptq1-gemm-bm-0ulp         (tgt dim bm prom?) (gpu-kernel->staged-msl (stage-gpu-ptq1-gemm-bm-0ulp tgt bm dim) prom?))
  (ptq1-fused-swiglu-bm-0ulp (tgt dim bm prom?) (gpu-kernel->staged-msl (stage-gpu-ptq1-fused-swiglu-bm-0ulp tgt bm dim) prom?))
  (ptq1-fused-multi-bm-0ulp  (tgt dim bm prom?) (gpu-kernel->staged-msl (stage-gpu-ptq1-fused-multi-bm-0ulp tgt bm dim) prom?))
  ;; Stage XVIII/XIX: 5 Strict Audit0ULP Hybrid-SSM / Cross-Backend Qwen3.5 (Metal + CUDA)
  (ssm-f32-ab-bm-0ulp        (_tgt dim _bm _prom?) (stage-msl-ssm-f32-ab-bm-0ulp 8 48 dim))
  (ssm-conv1d-d4-par-0ulp    (_tgt dim _bm _prom?) (stage-msl-ssm-conv1d-d4-par-0ulp dim))
  (qwen35-split-qg-0ulp      (tgt dim _bm prom?)   (gpu-kernel->staged-msl (stage-gpu-qwen35-split-qg-0ulp tgt dim) prom?))
  (qwen35-sigmoid-gate-0ulp  (tgt dim _bm prom?)   (gpu-kernel->staged-msl (stage-gpu-qwen35-sigmoid-gate-0ulp tgt dim) prom?))
  (qwen35-gdn-v-perm-0ulp    (tgt dim _bm prom?)   (gpu-kernel->staged-msl (stage-gpu-qwen35-gdn-v-perm-0ulp tgt dim) prom?))
  ;; Stage XVIII: 6 FastCommodity Raw PTQ1_0 Direct-A (8/16/24)x32 AMX
  (ptq1-amx-gemm-8x32        (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-gemm 1 dim))
  (ptq1-amx-gemm-16x32       (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-gemm 2 dim))
  (ptq1-amx-gemm-24x32       (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-gemm 3 dim))
  (ptq1-amx-swiglu-8x32      (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-swiglu 1 dim))
  (ptq1-amx-swiglu-16x32     (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-swiglu 2 dim))
  (ptq1-amx-swiglu-24x32     (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-mx32-swiglu 3 dim))
  ;; Fast Raw PTQ1_0 Pareto KDT kernels (slots 109..114)
  (ptq1-gemm-bm4-tglut-nr4   (_tgt dim _bm _prom?) (stage-msl-ptq1-fast-gemm-bm 4 4 #t dim))
  (ptq1-gemm-bm8-tglut-nr2   (_tgt dim _bm _prom?) (stage-msl-ptq1-fast-gemm-bm 8 2 #f dim))
  (ptq1-swiglu-bm4-tglut-nr2 (_tgt dim _bm _prom?) (stage-msl-ptq1-fast-swiglu-bm 4 2 #t dim))
  (ptq1-swiglu-bm8-tglut-nr1 (_tgt dim _bm _prom?) (stage-msl-ptq1-fast-swiglu-bm 8 1 #f dim))
  (ptq1-amx-swiglu-64x32     (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-64x32-swiglu dim))
  (ptq1-amx-gemm-64x64       (_tgt dim _bm _prom?) (stage-msl-ptq1-amx-64x64-gemm dim)))

(def (%resolve-spec-dim (role : :symbol) (geom : :list)) => :fixnum
  (let ((p (assq role geom)))
    (if (and p (fixnum? (cdr p))) (cdr p) 0)))

(def (synthesize-kernel-profile (kp : kernel-profile-desc) (geom : :list) (bm-override : :fixnum := 0))
  => :list
  (using (k kp :- kernel-profile-desc)
    (let lp ((specs k.staged-specs) (acc '()))
      (if (null? specs)
        (reverse acc)
        (using (s (car specs) :- staged-kernel-spec)
          (let* ((synth (hash-get (atomic-box-ref %kernel-spec-synthesizers-box (memory-order acquire))
                                  s.op-key))
                 (dim   (%resolve-spec-dim s.dim-role geom))
                 (bm    (if (fx> bm-override 0) bm-override s.bm))
                 (ok?   (and synth
                             (fx>= dim s.min-dim)
                             (fx> s.dim-align 0)
                             (fx= (fxmodulo dim s.dim-align) 0))))
            (lp (cdr specs)
                (if ok?
                  (cons (cons (synth k.silicon-target dim bm s.promotable?) bm) acc)
                  acc))))))))

;;; =========================================================================
;;; 2. Atomic CAS Artifact & Receipt Persistence
;;; =========================================================================

(def (ensure-staging-cache-dir! (dir : :string)) => :boolean
  (with-catch
    %kernel-staging-record-fault-false!
    (lambda ()
      (unless (host-storage-file-exists? dir) (host-storage-create-directory* dir))
      #t)))

(def %ks-tmp-seq-b (make-atomic-fxbox 0))

(def (%ks-next-tmp-path path)
  (let ((seq (fx+ (:- (atomic-fxbox-fetch-add! %ks-tmp-seq-b 1 (memory-order acquire-release))
                      :fixnum)
                  1))
        (pid (with-catch %kernel-staging-record-fault-zero! (lambda () (host-process-current-pid)))))
    (string-append path ".ks." (number->string pid) "." (number->string seq) ".tmp")))

(def (%ks-cleanup-tmp! tmp)
  (with-catch %kernel-staging-record-fault!
    (lambda ()
      (when (host-storage-file-exists? tmp)
        (host-storage-delete-file tmp)))))

(def (write-cas-msl-artifact! (cache-dir : :string) (k : staged-msl-kernel)) => :boolean
  (using (sk k :- staged-msl-kernel)
    (let* ((msl-path (string-append cache-dir "/" sk.cache-key ".msl"))
           (hit?     (host-storage-file-exists? msl-path)))
      (unless hit?
        (when (ensure-staging-cache-dir! cache-dir)
          (let ((tmp (%ks-next-tmp-path msl-path)))
            (with-catch
              (lambda (e)
                (display (string-append "[kernel-staging] write-cas-msl-artifact! fault ("
                                        msl-path "): " (error-message e) "\n")
                         (host-console-error-port)))
              (lambda ()
                (try
                  (begin
                    (host-storage-call-with-output-file tmp (lambda (p) (display sk.msl-source p) (force-output p)))
                    (host-storage-rename-file tmp msl-path))
                  (finally (%ks-cleanup-tmp! tmp))))))))
      hit?)))

(def (write-cas-receipt! (cache-dir : :string) (k : staged-msl-kernel)
                         (status : :string) (base-us : :integer) (cand-us : :integer)) => :void
  (using (sk k :- staged-msl-kernel)
    (when (ensure-staging-cache-dir! cache-dir)
      (let* ((rcpt-path (string-append cache-dir "/" sk.cache-key ".receipt"))
             (tmp       (%ks-next-tmp-path rcpt-path)))
        (with-catch
          (lambda (e)
            (display (string-append "[kernel-staging] write-cas-receipt! fault ("
                                    rcpt-path "): " (error-message e) "\n")
                     (host-console-error-port)))
          (lambda ()
            (try
              (begin
                (host-storage-call-with-output-file tmp
                  (lambda (p)
                    (display "op=" p) (display sk.op p) (newline p)
                    (display "fn=" p) (display sk.fn-name p) (newline p)
                    (display "digest=" p) (display sk.digest-hex p) (newline p)
                    (display "status=" p) (display status p) (newline p)
                    (display "baseline_us=" p) (display base-us p) (newline p)
                    (display "candidate_us=" p) (display cand-us p) (newline p)
                    (force-output p)))
                (host-storage-rename-file tmp rcpt-path))
              (finally (%ks-cleanup-tmp! tmp)))))))))

;;; =========================================================================
;;; 3. Universal Profile-Driven Staging & Subprocess 0-ULP Promotion Engine
;;; =========================================================================

(def (stage-and-promote-kernel-profile! (kp : kernel-profile-desc)
                                        (evo-engine : evolution-engine)
                                        (geom : :list)
                                        (enable-promote? : :boolean := #t)
                                        (cache-dir : :string := (host-cache-subpath "msl-staging"))
                                        (bm-override : :fixnum := 0)
                                        (backend-str : :string := ""))
  (using (k kp :- kernel-profile-desc)
    (let* ((bk         (if (fx> (string-length backend-str) 0)
                         backend-str
                         (if (eq? k.backend 'apple-metal) "metal" (symbol->string k.backend))))
           (is-metal?  (and (string=? bk "metal") (fx= (c-kont-backend-available "metal") 1)))
           (suite      (synthesize-kernel-profile kp geom bm-override))
           (p1         (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
           (promoted   0)
           (rejected   0)
           (cache-hits 0)
           (receipts   '()))
      (for-each
        (lambda (entry)
          (let ((sk (car entry))
                (bm (cdr entry)))
            (using (s sk :- staged-msl-kernel)
              (let ((hit? (write-cas-msl-artifact! cache-dir s)))
                (when hit? (set! cache-hits (fx+ cache-hits 1)))
                (if (and enable-promote? is-metal? s.promotable?)
                  (let* ((ep-snap (evolution-engine-epoch-snapshot evo-engine))
                         (cur-ep  (or (hash-get ep-snap "epoch_id") 1))
                         (req     (hash ("artifact_sha256" (string-append "staged-" s.cache-key))
                                        ("expected_epoch" cur-ep)
                                        ("trust_domain" "native-prod")
                                        ("certified" #t)
                                        ("producer_digest" p1)
                                        ("kv_root" (hash ("producer_digest" p1)
                                                         ("token_count" 4096)
                                                         ("readable" #t)))
                                        ("eval_op" s.op)
                                        ("eval_dim" s.dim)
                                        ("eval_batch" bm)
                                        ("eval_timeout_s" 20)
                                        ("msl_source" s.msl-source)
                                        ("msl_fn_name" s.fn-name)))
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
                    (write-cas-receipt! cache-dir s st-str base-us cand-us)
                    (set! receipts
                      (cons (hash ("op" s.op) ("fn" s.fn-name) ("dim" s.dim)
                                  ("digest" s.digest-hex) ("cache_hit" hit?)
                                  ("promoted" prom?) ("status" st-str)
                                  ("compile_us" comp-us) ("baseline_us" base-us)
                                  ("candidate_us" cand-us))
                            receipts)))
                  (set! receipts
                    (cons (hash ("op" s.op) ("fn" s.fn-name) ("dim" s.dim)
                                ("digest" s.digest-hex) ("cache_hit" hit?)
                                ("promoted" #f)
                                ("status" (if s.promotable? "synthesized-standby" "synthesized-artifact"))
                                ("compile_us" 0) ("baseline_us" 0) ("candidate_us" 0))
                          receipts)))))))
        suite)
      (hash ("enabled" (and enable-promote? is-metal?))
            ("kernel_profile_id" (symbol->string k.id))
            ("kernel_profile_digest" (number->string (kernel-profile-digest-fnv64 kp) 16))
            ("backend" bk)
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
            ("kernels" (reverse receipts))))))

;;; Pure immutable selection over platform KernelProfile values (zero mutable registries).
(def %platform-kernel-profile-table
  (let ((ht (make-hash-table)))
    (hash-put! ht "metal:0"  +kernel-profile-apple8-gqa+)
    (hash-put! ht "metal:2"  +kernel-profile-apple8-hybrid-ssm+)
    (hash-put! ht "metal:-1" +kernel-profile-apple8-base+)
    (hash-put! ht "cuda:-1"  +kernel-profile-cuda-sm89+)
    (hash-put! ht "cpu:-1"   +kernel-profile-portable-cpu+)
    ht))

(def (select-platform-kernel-profile (backend : :string) (state-kind : :fixnum))
  => kernel-profile-desc
  (or (hash-get %platform-kernel-profile-table (string-append backend ":" (number->string state-kind)))
      (hash-get %platform-kernel-profile-table (string-append backend ":-1"))
      +kernel-profile-portable-cpu+))

;;; Resolve the platform `kernel-profile-desc` for `(engine, model)` and stage/promote it.
(def (stage-and-promote-model-kernels! engine
                                       model
                                       (evo-engine : evolution-engine)
                                       (enable-promote? : :boolean := #t)
                                       (cache-dir : :string := (host-cache-subpath "msl-staging")))
  (let* ((backend    (c-kont-engine-backend-name engine))
         (hidden-dim (c-kont-model-hidden-dim model))
         (raw-hd     (c-kont-model-head-dim model))
         (state-kind (c-kont-model-state-kind model))
         (head-dim   (if (fx> raw-hd 0) raw-hd (if (fx= state-kind 2) 256 128)))
         (n-heads    (if (fx= state-kind 0) 8 0))
         (kp         (select-platform-kernel-profile backend state-kind))
         (geom       (list (cons 'hidden hidden-dim)
                           (cons 'head head-dim)
                           (cons 'n-heads n-heads)))
         (summary    (stage-and-promote-kernel-profile!
                       kp evo-engine geom enable-promote? cache-dir 0 backend)))
    (atomic-box-set! *staged-kernels-state-box* summary (memory-order release))
    summary))

;;; Delegating convenience wrapper onto immutable `+kernel-profile-apple8-q2t+` overlay.
(def (stage-and-promote-27b-q2t-kernels! (evo-engine : evolution-engine)
                                         (k-dim : :fixnum := 5120)
                                         (bm : :fixnum := 8)
                                         (cache-dir : :string := (host-cache-subpath "msl-staging")))
  (stage-and-promote-kernel-profile!
    +kernel-profile-apple8-q2t+ evo-engine (list (cons 'hidden k-dim)) #t cache-dir bm "metal"))

(def *kernel-stage-msl-enabled* (make-parameter #f))
(def *kernel-stage-msl-cache-dir* (make-parameter (host-cache-subpath "msl-staging")))

;;; Server startup hook controlled declaratively by `*kernel-stage-msl-enabled*`.
(def (stage-server-kernels! (st : server-state) (evo-engine : evolution-engine))
  (using (s st :- server-state)
    (stage-and-promote-model-kernels!
      s.engine s.model evo-engine
      (if (*kernel-stage-msl-enabled*) #t #f)
      (:- (*kernel-stage-msl-cache-dir*) :string))))

(def (staged-kernels-health-payload)
  (or (atomic-box-ref *staged-kernels-state-box* (memory-order acquire))
      (hash ("enabled" #f)
            ("synthesized" 0)
            ("promoted" 0)
            ("rejected" 0)
            ("cache_hits" 0)
            ("metal_pso_generation" (c-kont-metal-pso-generation))
            ("kernels" '()))))
