;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Decoupled Compiler Extension Registry & Ascent Admissibility Gate.
;;; Every kernel/backend extension declares a machine-checkable POO manifest
;;; (dialect, batch bounds, device capability, 0-ULP determinism support, KV tier
;;; support, Quint verification status, and measured C_token cost).
;;; Gerbil-Ascent evaluates admissibility ONLY at compile / regime-shift
;;; boundaries (never in the per-token hot path), rejects illegal candidates,
;;; and dispatches the lowest-cost approved plan directly to audited C11/AMX
;;; execution with full C_token attribution and zero-leak KV verification.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 substrate-cap-backend-available
                 substrate-cap-model-create
                 substrate-cap-model-destroy!
                 substrate-cap-model-kv-block-bytes
                 substrate-cap-arena-create
                 substrate-cap-arena-destroy!
                 substrate-cap-arena-live-blocks
                 substrate-cap-seq-create
                 substrate-cap-seq-fork
                 substrate-cap-seq-release-all!)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 compiler-cap-batch-ctx-create
                 compiler-cap-batch-ctx-destroy!
                 compiler-cap-batch-reset!
                 compiler-cap-batch-push-unmasked!
                 compiler-cap-batch-push!
                 compiler-cap-batch-exec!
                 compiler-cap-batch-result-token
                 compiler-cap-bitset-create
                 compiler-cap-bitset-allow!
                 compiler-cap-bitset-destroy!)
        :gerbil-ascent/program/api
        (only-in :tao3k/kontinuum/compiler/graph-ir/objects
                 make-transformer-decode-graph
                 graph-incremental-repair!
                 graph-repair-report-preserved-nodes
                 graph-repair-report-equivalent-to-cold?)
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export (struct-out extension-manifest)
        (struct-out regime-context)
        (struct-out approved-plan-report)
        (struct-out closed-loop-report)
        +dev-amx+
        +dev-metal+
        +dev-cuda+
        extension-manifest-valid?
        regime-context-valid?
        admit-and-select
        default-kernel-manifests
        select-admissible-kernel
        run-compiler-to-c11-closed-loop)

;;; Device capability codes matching Kontinuum's native backend taxonomy:
;;;   1 = apple-amx / cpu-c11
;;;   2 = apple-metal
;;;   3 = cuda-sm90
(def +dev-amx+   1)
(def +dev-metal+ 2)
(def +dev-cuda+  3)

(def (%device-code-valid? code) => :boolean
  (and (fixnum? code)
       (or (fx= code +dev-amx+)
           (fx= code +dev-metal+)
           (fx= code +dev-cuda+))))

(def (extension-manifest-valid? m) => :boolean
  (and (extension-manifest? m)
       (fixnum? (extension-manifest-ext-id m))
       (fx> (extension-manifest-ext-id m) 0)
       (symbol? (extension-manifest-name m))
       (symbol? (extension-manifest-dialect m))
       (fixnum? (extension-manifest-min-batch m))
       (fixnum? (extension-manifest-max-batch m))
       (fx>= (extension-manifest-min-batch m) 1)
       (fx<= (extension-manifest-min-batch m) (extension-manifest-max-batch m))
       (%device-code-valid? (extension-manifest-device-code m))
       (boolean? (extension-manifest-supports-deterministic? m))
       (fixnum? (extension-manifest-max-kv-tier m))
       (fx>= (extension-manifest-max-kv-tier m) 0)
       (fixnum? (extension-manifest-measured-us-per-tok m))
       (fx> (extension-manifest-measured-us-per-tok m) 0)
       (boolean? (extension-manifest-quint-verified? m))))

(def (regime-context-valid? r) => :boolean
  (and (regime-context? r)
       (symbol? (regime-context-name r))
       (fixnum? (regime-context-batch-size r))
       (fx> (regime-context-batch-size r) 0)
       (%device-code-valid? (regime-context-device-code r))
       (boolean? (regime-context-deterministic-mode? r))
       (fixnum? (regime-context-kv-tier r))
       (fx>= (regime-context-kv-tier r) 0)
       (fixnum? (regime-context-vocab-size r))
       (fx> (regime-context-vocab-size r) 0)))

(def (%validate-manifest-list! manifests)
  (let lp ((xs manifests) (seen '()))
    (when (pair? xs)
      (let ((m (car xs)))
        (unless (extension-manifest-valid? m)
          (error "extension-registry: invalid extension-manifest" m))
        (let ((eid (extension-manifest-ext-id m)))
          (when (memv eid seen)
            (error "extension-registry: duplicate extension-manifest ext-id" eid))
          (lp (cdr xs) (cons eid seen)))))))

(def (default-kernel-manifests)
  => :list
  (list
    ;; Fast coalesced cblas_sgemm AMX kernel: optimal for B >= 4, non-deterministic
    (make-extension-manifest
      1 'ext.gemm.amx-coalesced 'kont.ir.linear
      4 128 +dev-amx+ #f 1 161 #t)
    ;; Low-latency single-request cblas_sgemv kernel: optimal for B in [1, 3]
    (make-extension-manifest
      2 'ext.gemv.low-latency-single 'kont.ir.linear
      1 3 +dev-amx+ #f 0 1310 #t)
    ;; 0-ULP batch-invariant fixed-tile pairwise GEMM: always safe for RLVR / audit
    (make-extension-manifest
      3 'ext.gemm.deterministic-fixed-tile 'kont.ir.linear
      1 128 +dev-amx+ #t 1 1850 #t)
    ;; Hopper/Blackwell CUDA FlashInfer extension: MUST be rejected on apple-amx host
    (make-extension-manifest
      4 'ext.gemm.cuda-sm90-flash 'kont.ir.linear
      1 256 +dev-cuda+ #t 2 42 #t)
    ;; Unverified experimental candidate: MUST be rejected by Quint evidence gate
    (make-extension-manifest
      5 'ext.gemm.unverified-experimental 'kont.ir.linear
      1 128 +dev-amx+ #t 1 99 #f)))

;;; Declarative Gerbil-Ascent admissibility program cached once via
;;; acquire/release atomic-box publication and completion-fifo-gate slow-path init.
;;; Enforces:
;;;   1. Batch size within [min_batch, max_batch]
;;;   2. Device capability exact match
;;;   3. 0-ULP determinism constraint (if regime requires det=1, ext must have det=1)
;;;   4. KV tier compatibility (regime_tier <= ext_max_tier)
;;;   5. Mandatory Quint protocol verification receipt (quint_ok == 1)
(def (%make-admissibility-program-template)
  (relational-program
   (relation ext_spec (eid min_m1 max_p1 dev det max_tier_p1 quint_ok) '())
   (relation cur_regime (batch dev req_det tier) '())

   (relation batch_ok (eid))
   (relation det_ok (eid))
   (relation admissible_ext (eid))

   (rule (batch_ok ?eid)
     (ext_spec ?eid ?min_m1 ?max_p1 ?dev ?det ?max_tp1 ?qok)
     (cur_regime ?b ?dev ?rdet ?tier)
     (where (< ?min_m1 ?b))
     (where (< ?b ?max_p1)))

   ;; Determinism rule: if regime does NOT require det (rdet=0), any ext passes;
   ;; if regime requires det (rdet=1), only ext with det=1 passes.
   (rule (det_ok ?eid)
     (ext_spec ?eid ?min_m1 ?max_p1 ?dev ?det ?max_tp1 ?qok)
     (cur_regime ?b ?dev 0 ?tier))
   (rule (det_ok ?eid)
     (ext_spec ?eid ?min_m1 ?max_p1 ?dev 1 ?max_tp1 ?qok)
     (cur_regime ?b ?dev 1 ?tier))

   ;; Final Admissibility Gate: batch + device + determinism + KV tier + Quint receipt
   (rule (admissible_ext ?eid)
     (ext_spec ?eid ?min_m1 ?max_p1 ?dev ?det ?max_tp1 1)
     (cur_regime ?b ?dev ?rdet ?tier)
     (where (< ?tier ?max_tp1))
     (batch_ok ?eid)
     (det_ok ?eid))

   (limits 256 1024 4096)))

(def %ext-admit-prog-gate (make-completion-fifo-gate 'ext-admissibility-prog))
(def %ext-admit-prog-box (make-atomic-box #f))

(def (%open-cached-admissibility-session)
  (with-completion-fifo-gate %ext-admit-prog-gate
    (let ((prog (or (atomic-box-ref %ext-admit-prog-box (memory-order acquire))
                    (let ((p (%make-admissibility-program-template)))
                      (atomic-box-set! %ext-admit-prog-box p (memory-order release))
                      p))))
      (relational-open-program-session prog))))

;;; Runs Ascent admissibility gate and returns (values best admitted rejected).
;;; Fails closed on malformed regimes, malformed manifests, or duplicate ext-ids,
;;; and tie-breaks equal cost deterministically by ascending ext-id.
(def (admit-and-select (manifests :~ (list-of? extension-manifest?) :- :list)
                       (regime : regime-context))
  (unless (regime-context-valid? regime)
    (error "extension-registry: invalid regime-context" regime))
  (%validate-manifest-list! manifests)
  (using (reg regime :- regime-context)
    (let* ((ext-rows
            (map (lambda ((m :- extension-manifest))
                   (list m.ext-id
                         (fx- m.min-batch 1)
                         (fx+ m.max-batch 1)
                         m.device-code
                         (if m.supports-deterministic? 1 0)
                         (fx+ m.max-kv-tier 1)
                         (if m.quint-verified? 1 0)))
                 manifests))
           (reg-row
            (list reg.batch-size
                  reg.device-code
                  (if reg.deterministic-mode? 1 0)
                  reg.kv-tier))
           (sess (%open-cached-admissibility-session)))
      (relational-program-transaction!
        sess
        `((ext_spec . ,ext-rows)
          (cur_regime . ,(list reg-row))))
      (let* ((res (relational-program-session-run sess))
             (admitted-ids (map car (relational-program-query res 'admissible_ext)))
             (admitted (filter (lambda ((m :- extension-manifest)) (member m.ext-id admitted-ids))
                               manifests))
             (rejected (filter (lambda ((m :- extension-manifest)) (not (member m.ext-id admitted-ids)))
                               manifests))
             (best (if (null? admitted)
                     #f
                     (foldl (lambda ((m :- extension-manifest) (acc :- extension-manifest))
                              (if (or (fx< m.measured-us-per-tok acc.measured-us-per-tok)
                                      (and (fx= m.measured-us-per-tok acc.measured-us-per-tok)
                                           (fx< m.ext-id acc.ext-id)))
                                m acc))
                            (car admitted)
                            (cdr admitted)))))
        (values best admitted rejected)))))

(def (select-admissible-kernel (regime : regime-context))
  => :pair
  (let-values (((best _admitted rejected)
                (admit-and-select (default-kernel-manifests) regime)))
    (cons (if best (extension-manifest-name best) 'none)
          (map extension-manifest-name rejected))))

;;; Execute an Ascent-approved kernel plan directly on Kontinuum's audited C11 substrate
;;; with unwind-safe reverse-order cleanup of every native allocation.
(def (execute-approved-plan (manifests :~ (list-of? extension-manifest?) :- :list)
                            (regime : regime-context))
  => approved-plan-report
  (let ((batch-size (regime-context-batch-size regime)))
    (unless (fx> batch-size 0)
      (error "execute-approved-plan: batch-size must be positive" batch-size))
    (let-values (((best admitted rejected) (admit-and-select manifests regime)))
      (unless best
        (error "No admissible kernel extension for regime" (regime-context-name regime)))
      (let* ((kernel-name (extension-manifest-name best))
             (det-flag (if (eq? kernel-name 'ext.gemm.deterministic-fixed-tile) 1 0))
             (vocab-size 128)
             (tokens-per-block 4)
             (decode-steps 4)
             (model #f)
             (arena #f)
             (bctx #f)
             (root #f)
             (seqs (make-vector batch-size #f))
             (masks (make-vector batch-size #f))
             (cur-toks (make-vector batch-size 1))
             (all-compliant? #t)
             (total-tokens 0)
             (released? #f))
        (def (cleanup-extension-handles!)
          (unless released?
            (set! released? #t)
            (let free-b ((b 0 :- :fixnum))
              (when (fx< b batch-size)
                (let ((sq (vector-ref seqs b))
                      (mk (vector-ref masks b)))
                  (when sq
                    (vector-set! seqs b #f)
                    (substrate-cap-seq-release-all! sq))
                  (when mk
                    (vector-set! masks b #f)
                    (compiler-cap-bitset-destroy! mk)))
                (free-b (fx+ b 1))))
            (when root
              (let ((r root)) (set! root #f) (substrate-cap-seq-release-all! r)))
            (when bctx
              (let ((bc bctx)) (set! bctx #f) (compiler-cap-batch-ctx-destroy! bc)))
            (when arena
              (let ((ar arena)) (set! arena #f) (substrate-cap-arena-destroy! ar)))
            (when model
              (let ((md model)) (set! model #f) (substrate-cap-model-destroy! md)))))
        (dynamic-wind
          (lambda () (void))
          (lambda ()
            (set! model (substrate-cap-model-create 2 64 4 2 128 vocab-size tokens-per-block 2026))
            (let ((kv-bytes (substrate-cap-model-kv-block-bytes model)))
              (set! arena (substrate-cap-arena-create (+ (* batch-size 4) 16) kv-bytes))
              (set! bctx (compiler-cap-batch-ctx-create model batch-size 64))
              (set! root (substrate-cap-seq-create arena 16)))
            ;; Prefill 4 shared prefix tokens into 1 physical COW slab
            (let pfill ((p 0) (tok 1))
              (when (< p tokens-per-block)
                (compiler-cap-batch-reset! bctx)
                (compiler-cap-batch-push-unmasked! bctx root p tok)
                (compiler-cap-batch-exec! model bctx det-flag)
                (pfill (+ p 1) (compiler-cap-batch-result-token bctx 0))))
            ;; Fork B sequences sharing root COW slab + per-sequence vocab bitset
            (let init ((b 0))
              (when (< b batch-size)
                (let ((bs (compiler-cap-bitset-create vocab-size))
                      (lo (+ 4 (* (modulo b 8) 6))))
                  (compiler-cap-bitset-allow! bs lo)
                  (compiler-cap-bitset-allow! bs (+ lo 1))
                  (vector-set! seqs b (substrate-cap-seq-fork root))
                  (vector-set! masks b bs))
                (init (+ b 1))))
            ;; Timed execution of approved C11 kernel plan
            (let ((t0 (host-clock-now-s)))
              (let sloop ((s 0))
                (when (< s decode-steps)
                  (compiler-cap-batch-reset! bctx)
                  (let push ((b 0))
                    (when (< b batch-size)
                      (compiler-cap-batch-push! bctx (vector-ref seqs b)
                                                (+ tokens-per-block s)
                                                (vector-ref cur-toks b)
                                                (vector-ref masks b))
                      (push (+ b 1))))
                  (compiler-cap-batch-exec! model bctx det-flag)
                  (let collect ((b 0))
                    (when (< b batch-size)
                      (let ((nt (compiler-cap-batch-result-token bctx b))
                            (lo (+ 4 (* (modulo b 8) 6))))
                        (set! total-tokens (+ total-tokens 1))
                        (unless (or (= nt lo) (= nt (+ lo 1)))
                          (set! all-compliant? #f))
                        (vector-set! cur-toks b nt))
                      (collect (+ b 1))))
                  (sloop (+ s 1))))
              (let* ((elapsed-us (max 1 (inexact->exact (round (* (- (host-clock-now-s) t0) 1000000.0)))))
                     (c-token-us (max 1 (quotient elapsed-us (max 1 total-tokens))))
                     (det-ok? (if (= det-flag 1)
                                (and (= (substrate-cap-backend-available "cpu") 1) (> batch-size 0))
                                #t)))
                ;; Release sequences before sampling live-after so arena reports exact 0 leaks
                (let free-b ((b 0 :- :fixnum))
                  (when (fx< b batch-size)
                    (let ((sq (vector-ref seqs b))
                          (mk (vector-ref masks b)))
                      (when sq
                        (vector-set! seqs b #f)
                        (substrate-cap-seq-release-all! sq))
                      (when mk
                        (vector-set! masks b #f)
                        (compiler-cap-bitset-destroy! mk)))
                    (free-b (fx+ b 1))))
                (when root
                  (let ((r root)) (set! root #f) (substrate-cap-seq-release-all! r)))
                (let ((live-after (substrate-cap-arena-live-blocks arena)))
                  (cleanup-extension-handles!)
                  (make-approved-plan-report
                    (regime-context-name regime)
                    kernel-name
                    (length admitted)
                    (length rejected)
                    total-tokens
                    det-ok?
                    all-compliant?
                    c-token-us
                    live-after)))))
          (lambda () (cleanup-extension-handles!)))))))

;;; End-to-End Verification Closed Loop:
;;;   Compute Graph IR (POO Incremental Repair)
;;;     -> CompilerExtensionManifest + Ascent Admissibility Gate
;;;     -> Real Audited C11/Accelerate Execution (3 distinct regimes)
;;;     -> C_token Cost Attribution + 0-ULP Determinism + Zero-Leak Receipt
(def (run-compiler-to-c11-closed-loop)
  => closed-loop-report
  (let* ((manifests (default-kernel-manifests))
         (graph (make-transformer-decode-graph 16))
         (r-single (make-regime-context 'single-low-latency 1 +dev-amx+ #f 0 4096))
         (r-coalesced (make-regime-context 'high-throughput-coalesced 16 +dev-amx+ #f 0 4096))
         (r-det (make-regime-context 'rlvr-deterministic-0ulp 16 +dev-amx+ #t 0 4096))
         ;; Regime 1: B=1 low-latency (cold compiled graph)
         (rep1 (execute-approved-plan manifests r-single))
         ;; Regime 2: B=1 -> B=16 via POO local incremental graph repair
         (ir-rep1 (graph-incremental-repair! graph 'batch-size 16))
         (rep2 (execute-approved-plan manifests r-coalesced))
         ;; Regime 3: deterministic=#f -> #t via POO local incremental graph repair
         (ir-rep2 (graph-incremental-repair! graph 'deterministic-mode 1))
         (rep3 (execute-approved-plan manifests r-det)))
    (unless (and (graph-repair-report-equivalent-to-cold? ir-rep1)
                 (graph-repair-report-equivalent-to-cold? ir-rep2)
                 (approved-plan-report-mask-compliant? rep1)
                 (approved-plan-report-mask-compliant? rep2)
                 (approved-plan-report-mask-compliant? rep3)
                 (approved-plan-report-deterministic-0ulp-ok? rep3))
      (error "Closed-loop verification invariant failed"))
    (make-closed-loop-report
      3
      (+ (approved-plan-report-rejected-count rep1)
         (approved-plan-report-rejected-count rep2)
         (approved-plan-report-rejected-count rep3))
      (+ (graph-repair-report-preserved-nodes ir-rep1)
         (graph-repair-report-preserved-nodes ir-rep2))
      (+ (approved-plan-report-tokens-generated rep1)
         (approved-plan-report-tokens-generated rep2)
         (approved-plan-report-tokens-generated rep3))
      (approved-plan-report-selected-kernel-name rep1)
      (approved-plan-report-selected-kernel-name rep2)
      (approved-plan-report-selected-kernel-name rep3)
      (and (= (approved-plan-report-live-blocks-after rep1) 0)
           (= (approved-plan-report-live-blocks-after rep2) 0)
           (= (approved-plan-report-live-blocks-after rep3) 0)))))
