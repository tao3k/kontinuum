;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3, `[RED-NEG]`, ABBA & Vyzo `26.02` PBT Suite for:
;;;   - Gate A: Pending-Commit Async GPU Ticket Conservation (`device-program.ss`)
;;;   - Gate B: `Std.Protocols.DispatchGuard` & Draft-Federation Arbiter Coherence + ABBA
;;;   - Gate C: Serving-Plane Dual-Channel CLOS Coherence Across All 3 Engines
;;;   - Gate D: Slice & Sparse-Expert Residency Guarded Dispatch ABBA + Live `.defmethod`
;;;   - Gate E: Vyzo `26.02` Modularization Parity (`emmu-slab-arena`, `concurrent-tape-dag`, `tile-op-mixins`)

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/mop .defmethod prototype qualifier)
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/protocols/dispatch-guard
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
        :tao3k/kontinuum/std/algorithms/concurrent-tape-dag-ops
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/lease/emmu-slab-seq-access
        :tao3k/kontinuum/std/lease/slice-residency-governor
        :tao3k/kontinuum/std/lease/sparse-expert-residency
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-contracts-and-schedules
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter)

(export pending-commit-saga-arbiter-coherence-residency-and-vyzo-pbt-test)

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

(def (%abba-measure-us iters baseline-fn guarded-fn)
  ;; Warmup both paths once before ABBA interleaving
  (baseline-fn 4)
  (guarded-fn 4)
  (let* ((half (fxmax 1 (fxquotient iters 2)))
         (t0 (%now-us)) (_ (baseline-fn half)) (a1 (fxmax 1 (fx- (%now-us) t0)))
         (t1 (%now-us)) (_ (guarded-fn  half)) (b1 (fxmax 1 (fx- (%now-us) t1)))
         (t2 (%now-us)) (_ (guarded-fn  half)) (b2 (fxmax 1 (fx- (%now-us) t2)))
         (t3 (%now-us)) (_ (baseline-fn half)) (a2 (fxmax 1 (fx- (%now-us) t3))))
    (values (fx+ a1 a2) (fx+ b1 b2))))

(def pending-commit-saga-arbiter-coherence-residency-and-vyzo-pbt-test
  (test-suite "Pending-Commit Saga, Draft-Arbiter & Serving-Plane CLOS Coherence, Residency Governance & Vyzo Splits"

    ;; -----------------------------------------------------------------------
    ;; Gate A: Live Metal 3 Pending-Commit Async GPU Ticket Conservation
    ;; -----------------------------------------------------------------------
    (test-case "Gate A: live Metal 3 pending-commit auto-drain preserves zero orphaned tickets"
      (dock-blind-gpu-device-capability!)
      (let* ((prog (gpu-prog-create #f 64))
             (b0   (gpu-prog-alloc-raw-buf! prog 4096 0))
             (b1   (gpu-prog-alloc-raw-buf! prog 4096 0))
             (tape (make-u8vector +dev-disp-bytes+ 0))
             (src  (make-u32vector 16 0))
             (dst  (make-u32vector 16 0))
             (submits 0)
             (bad-waits 0))
        (unwind-protect
          (begin
            (pack-gpu-blit-copy-256b! tape 0 b0 b1 64 0 0)
            (do ((i 0 (fx+ i 1))) ((fx>= i 256))
              (u32vector-set! src 0 (fx+ i 100))
              (gpu-prog-write-u32! prog b0 0 src 16)
              (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                (check (fx>= tk 0) => #t)
                (set! submits (fx+ submits 1))
                ;; Consecutive overwrite WITHOUT manual intervening drain MUST auto-drain prior tk!
                (gpu-prog-record-pending-commit! prog tk)
                ;; Periodically test negative-ticket reset while a live pending ticket is active
                (when (fx= (fxmodulo i 32) 31)
                  (gpu-prog-record-pending-commit! prog -1)
                  (gpu-prog-release-tickets! prog))))
            (let ((rc (gpu-prog-drain-pending-commit! prog)))
              (when (not (fx= rc 0)) (set! bad-waits (fx+ bad-waits 1))))
            (gpu-prog-release-tickets! prog)
            (gpu-prog-read-u32! prog b1 0 dst 16)
            (check submits => 256)
            (check bad-waits => 0)
            (check (u32vector-ref dst 0) => 355)
            (displayln "[GATE-A] live-metal3 pending-commit submits=" submits
                       " bad_waits=" bad-waits " tail_word=" (u32vector-ref dst 0)))
          (gpu-prog-close! prog))))

    ;; -----------------------------------------------------------------------
    ;; Gate B: Std.Protocols.DispatchGuard + Draft-Federation Arbiter ABBA & Live Override
    ;; -----------------------------------------------------------------------
    (test-case "Gate B: DispatchGuard & draft-federation-arbiter ABBA + live raw .defmethod invalidation"
      (let ((g (make-clos-revision-guard draft-federation-arbitrate-depth$clos-generic)))
        (check (clos-dispatch-guard-coherent? g) => #t)
        (check (clos-dispatch-guard-live-revision g) => (clos-dispatch-guard-baseline-revision g))
        ;; Parity across all draft-federation tiers
        (for-each
          (lambda (cfg)
            (let ((sn (list-ref cfg 0)) (sb (list-ref cfg 1)) (sd (list-ref cfg 2))
                  (tn (list-ref cfg 3)) (tr (list-ref cfg 4)) (tw (list-ref cfg 5)))
              (check (draft-federation-arbitrate-depth-guarded DraftFederationArbiter. sn sb sd tn tr tw)
                     => (draft-federation-arbitrate-depth DraftFederationArbiter. sn sb sd tn tr tw))
              (check (draft-federation-arbitrate-depth-guarded QuotientDraftFederationArbiter. sn sb sd tn tr tw)
                     => (draft-federation-arbitrate-depth QuotientDraftFederationArbiter. sn sb sd tn tr tw))))
          '((1 0 0 4 hi6 6) (4 0 3 4 hi6 6) (4 2 6 7 hi6 6) (4 0 4 4 lo4 6) (4 2 4 8 lo4 6) (3 0 2 4 cjk2 2) (4 0 6 5 scoped-w16 16)))
        ;; ABBA latency audit: guarded inline-cache vs uncached CLOS dispatch
        (let-values (((base-us grd-us)
                      (%abba-measure-us
                        300
                        (lambda (n)
                          (do ((i 0 (fx+ i 1))) ((fx>= i n))
                            (draft-federation-arbitrate-depth DraftFederationArbiter. 4 0 3 4 'hi6 6)))
                        (lambda (n)
                          (do ((i 0 (fx+ i 1))) ((fx>= i n))
                            (draft-federation-arbitrate-depth-guarded DraftFederationArbiter. 4 0 3 4 'hi6 6))))))
          (let ((speedup (/ (exact->inexact base-us) (exact->inexact grd-us))))
            (displayln "[GATE-B] draft-arbiter ABBA raw_us=" base-us " guarded_us=" grd-us
                       " speedup=" speedup "x")
            (check (>= speedup 20.0) => #t)))
        ;; [RED-NEG]: Live raw .defmethod :around override MUST immediately invalidate guard & select-wave!
        (.defmethod (draft-federation-arbitrate-depth (a (prototype DraftFederationArbiter.))
                                                      sx-len sx-branches sx-match-depth
                                                      tj-len tj-tier tj-window)
          (qualifier around)
          (if (fx= (:- sx-len :fixnum) 999)
            'trace-jit
            (call-next-method)))
        (check (clos-dispatch-guard-coherent? g) => #f)
        (check (draft-federation-arbitrate-depth-guarded DraftFederationArbiter. 999 0 6 0 'miss 0) => 'trace-jit)
        (check (draft-federation-arbitrate-depth-guarded DraftFederationArbiter. 4 0 6 2 'lo4 4) => 'suffix)))

    ;; -----------------------------------------------------------------------
    ;; Gate C: Serving-Plane Dual-Channel CLOS Coherence Across All 3 Engines
    ;; -----------------------------------------------------------------------
    (test-case "Gate C: dual-channel DispatchGuard catches raw .defmethod across all 3 serving-plane engines"
      (let* ((sum-cod (make-request-signal-summary #f #f 2 #t #f #f 2 128 0.0 1))
             (wreq    (make-wave-admission-request 64 1000 2000 1 7 7 #t))
             (hdag    (parse-template-into-hole-dag "fn {{HOLE:h0:identifier}}() {}" 'mcone-coding-edit 7 16))
             (hspec   (vector-ref (mcone-hole-dag-holes hdag) 0))
             (breq    (make-mcone-batch-admission-req 2 #t 7 7 #t 64 1000 2000 1))
             (probe   (make-msb-plane-probe "req-1" 0 10 11 100 50 5 64 64 "ok"))
             (mdec    (make-moe-prune-decision #t 8 2 6 40 5))
             (sev     (sev-store-create 16))
             (fwrule  (make-symbolic-fast-weight-rule "r1" 'symbolic-fast-weight '() '() "x" 0 1 2 7 0 0 (make-atomic-fxbox 0))))
        ;; Baseline sanity before raw .defmethod mutations
        (check (eq? (classify-serving-regime-fast DefaultSpanServingEngine. sum-cod) CodingEditRegime.) => #t)
        (check (admit-serving-wave?-fast SpanServingAdmissionPolicyBase. #f wreq) => #t)
        (check (verify-hole-type-contract-fast MConeCodingEditRegime. hspec "valid_ident") => #t)
        (check (admit-mcone-parallel-batch?-fast MConeBatchAdmissionPolicy. #f breq) => #t)
        (check (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. probe) => 'msb-only)
        (check (admit-moe-expert-prune?-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. mdec) => #t)
        ;; Install raw `.defmethod` overrides (ZERO tracked-epoch bump!) on all 7 serving-plane generics
        (.defmethod (classify-serving-regime (eng (prototype SpanServingEngineBase.)) summary)
          (qualifier around)
          (if (fx= (request-signal-summary-prompt-bytes (:- summary request-signal-summary)) 777)
            ToolCallRegime.
            (call-next-method)))
        (.defmethod (admit-serving-wave? (pol (prototype SpanServingAdmissionPolicyBase.)) _ledger wave-req)
          (qualifier (contract-and))
          (not (fx= (wave-admission-request-vsync-us (:- wave-req wave-admission-request)) 777)))
        (.defmethod (verify-hole-type-contract (_reg (prototype CodingEditRegime.)) _hs txt)
          (qualifier around)
          (if (string=? (:- txt :string) "sentinel_reject") #f (call-next-method)))
        (.defmethod (admit-mcone-parallel-batch? (pol (prototype MConeBatchAdmissionPolicy.)) _ledger req)
          (qualifier (contract-and))
          (not (fx= (mcone-batch-admission-req-vsync-us (:- req mcone-batch-admission-req)) 777)))
        (.defmethod (select-bitplane-precision (eng (prototype BitPlaneFastWeightEngine.)) _reg probe)
          (qualifier around)
          (if (fx= (msb-plane-probe-step-idx (:- probe msb-plane-probe)) 777)
            'lazy-lsb-upgrade
            (call-next-method)))
        (.defmethod (admit-moe-expert-prune? (eng (prototype BitPlaneFastWeightEngine.)) _reg dec)
          (qualifier (contract-and))
          (not (fx= (moe-prune-decision-margin (:- dec moe-prune-decision)) 777)))
        (let ((fw-hook-hit? #f))
          (.defmethod (admit-symbolic-fastweight-rule? (eng (prototype BitPlaneFastWeightEngine.)) _reg _ctx)
            (qualifier (contract-and))
            (set! fw-hook-hit? #t)
            #f)
          ;; Assert ALL 7 `-fast` dispatchers immediately detect the raw `.defmethod` via DispatchGuard!
          (let ((sum-777 (make-request-signal-summary #f #f 2 #t #f #f 2 777 0.0 1))
                (wreq-777 (make-wave-admission-request 64 777 2000 1 7 7 #t))
                (breq-777 (make-mcone-batch-admission-req 2 #t 7 7 #t 64 777 2000 1))
                (probe-777 (make-msb-plane-probe "req-777" 777 10 11 100 50 5 64 64 "ok"))
                (mdec-777 (make-moe-prune-decision #t 8 2 6 777 5)))
            (check (eq? (classify-serving-regime-fast DefaultSpanServingEngine. sum-777) ToolCallRegime.) => #t)
            (check (admit-serving-wave?-fast SpanServingAdmissionPolicyBase. #f wreq-777) => #f)
            (check (verify-hole-type-contract-fast MConeCodingEditRegime. hspec "sentinel_reject") => #f)
            (check (admit-mcone-parallel-batch?-fast MConeBatchAdmissionPolicy. #f breq-777) => #f)
            (check (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. probe-777) => 'lazy-lsb-upgrade)
            (check (admit-moe-expert-prune?-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. mdec-777) => #f)
            (check (admit-symbolic-fastweight-rule?-fast BitPlaneFastWeightEngine. SymbolicFastWeightRegime. fwrule 7 0 sev) => #f)
            (check fw-hook-hit? => #t)))
        (displayln "[GATE-C] serving-plane dual-channel raw-.defmethod coherence=7/7 OK")))

    ;; -----------------------------------------------------------------------
    ;; Gate D: Slice & Sparse-Expert Residency Guarded Dispatch ABBA + Live Override
    ;; -----------------------------------------------------------------------
    (test-case "Gate D: slice & sparse-expert residency ABBA speedup + live raw .defmethod invalidation"
      ;; 1. Slice residency parity & ABBA
      (for-each
        (lambda (lvl)
          (check (classify-slice-residency-mode #t lvl #t #f)
                 => (slice-residency-classify-mode DefaultSliceResidencyPolicy. #t lvl #t #f))
          (check (slice-residency-kv-slice-cap 192 #t lvl #t)
                 => (slice-residency-project-kv-slice DefaultSliceResidencyPolicy. 192 #t lvl #t))
          (check (slice-residency-spec-verify-cap 8 #t lvl #t)
                 => (slice-residency-project-spec-cap DefaultSliceResidencyPolicy. 8 #t lvl #t))
          (check (slice-residency-kdt-sram-ceiling 32768 #t lvl #t)
                 => (slice-residency-project-kdt-sram DefaultSliceResidencyPolicy. 32768 #t lvl #t)))
        '(0 1 2 3))
      (let-values (((base-us grd-us)
                    (%abba-measure-us
                      160
                      (lambda (n)
                        (do ((i 0 (fx+ i 1))) ((fx>= i n))
                          (slice-residency-classify-mode DefaultSliceResidencyPolicy. #t 1 #t #f)
                          (slice-residency-project-kv-slice DefaultSliceResidencyPolicy. 192 #t 1 #t)
                          (slice-residency-project-spec-cap DefaultSliceResidencyPolicy. 8 #t 1 #t)
                          (slice-residency-project-kdt-sram DefaultSliceResidencyPolicy. 32768 #t 1 #t)))
                      (lambda (n)
                        (do ((i 0 (fx+ i 1))) ((fx>= i n))
                          (classify-slice-residency-mode #t 1 #t #f)
                          (slice-residency-kv-slice-cap 192 #t 1 #t)
                          (slice-residency-spec-verify-cap 8 #t 1 #t)
                          (slice-residency-kdt-sram-ceiling 32768 #t 1 #t))))))
        (let ((speedup (/ (exact->inexact base-us) (exact->inexact grd-us))))
          (displayln "[GATE-D1] slice-residency ABBA raw_us=" base-us " guarded_us=" grd-us
                     " speedup=" speedup "x")
          (check (>= speedup 50.0) => #t)))
      ;; 2. Sparse-expert residency 128-slot eviction scan ABBA + C4 tier order
      (let ((ctrl (create-sparse-expert-controller 200)))
        (sparse-expert-register-spine! ctrl 'spine-norm 10)
        (do ((e 0 (fx+ e 1))) ((fx>= e 128))
          (sparse-expert-register! ctrl 0 e 1)
          (if (fx< e 64)
            (sparse-expert-speculative-prefetch! ctrl (cons 0 e))
            (let-values (((_ok slots) (sparse-expert-admit-sub-wave! ctrl (list (cons 0 e)))))
              (sparse-expert-complete-sub-wave! ctrl slots))))
        (let-values (((raw-us grd-us)
                      (%abba-measure-us
                        128
                        (lambda (n)
                          (do ((i 0 (fx+ i 1))) ((fx>= i n))
                            (sparse-residency-tier-evictable? SparseExpertResidencyGovernor. +tier-warm-prefetch+)))
                        (lambda (n)
                          (do ((i 0 (fx+ i 1))) ((fx>= i n))
                            (sparse-residency-tier-evictable?-guarded SparseExpertResidencyGovernor. +tier-warm-prefetch+))))))
          (let ((speedup (/ (exact->inexact raw-us) (exact->inexact grd-us))))
            (displayln "[GATE-D2] sparse-expert-residency ABBA raw_us=" raw-us " guarded_us=" grd-us
                       " speedup=" speedup "x")
            (check (>= speedup 50.0) => #t)))
        (let ((evicted-ranks '()))
          (let ((n-ev (sparse-expert-evict-unpinned! ctrl 64
                        (lambda (sl) (set! evicted-ranks (cons (sparse-expert-slot-expert-id sl) evicted-ranks))))))
            (check n-ev => 64)
            ;; All 64 WarmPrefetch experts (0..63) MUST be evicted strictly before HotRegime (64..127)!
            (check (andmap (lambda (eid) (fx< eid 64)) evicted-ranks) => #t))))
      ;; 3. [RED-NEG]: Live raw .defmethod overrides immediately invalidate both residency guards!
      (.defmethod (slice-residency-classify-mode (pol (prototype SliceResidencyBase.))
                                                 admit-gpu? pressure-level mem-admit? zero-gpu?)
        (qualifier around)
        (if (fx= (:- pressure-level :fixnum) 77) 'custom-residency-override (call-next-method)))
      (.defmethod (sparse-residency-thrash-window (pol (prototype WarmPrefetchMixin.)))
        (qualifier around)
        9)
      (check (classify-slice-residency-mode #t 77 #t #f) => 'custom-residency-override)
      (check (sparse-residency-thrash-window-guarded SparseExpertResidencyGovernor.) => 9))

    ;; -----------------------------------------------------------------------
    ;; Gate E: Vyzo 26.02 Modularization Parity
    ;; -----------------------------------------------------------------------
    (test-case "Gate E: Vyzo 26.02 split parity (emmu-slab-arena, concurrent-tape-dag, tile-op-mixins)"
      ;; 1. emmu-slab-arena + emmu-slab-seq-access
      (let* ((a (emmu-arena-create 32 64))
             (s1 (emmu-seq-create a 8))
             (b0 (emmu-seq-append-new-block! s1))
             (payload (make-u8vector 64 42)))
        (check (fx>= b0 0) => #t)
        (check (emmu-slab-write-bytes! a b0 payload 0 64) => 0)
        (let* ((s2 (emmu-seq-fork s1))
               (dst (make-u8vector 64 0))
               (lens (make-s32vector 1 64))
               (bids (make-s32vector 1 -1)))
          (check (emmu-seq-block-count s2) => 1)
          (check (emmu-seq-block-at s2 0) => b0)
          (check (emmu-seq-read-blocks-batch! s2 0 1 (vector dst) lens bids) => 1)
          (check (u8vector-ref dst 0) => 42)
          (check (emmu-seq-borrow-read-blocks! s2 0 1 bids
                   (lambda (bk boff bpb bs cnt vfn)
                     (and (vfn) (fx= cnt 1)
                          (u8vector-ref bk (fx+ boff (fx* (s32vector-ref bs 0) bpb))))))
                 => 42)
          (emmu-seq-release-all! s2))
        (emmu-seq-release-all! s1)
        (emmu-arena-destroy! a))
      ;; 2. concurrent-tape-dag + concurrent-tape-dag-ops
      (let ((n0 (make-dag-node (list (make-dag-access 1 'all)) (list (make-dag-access 2 'all)) #f))
            (n1 (make-dag-node (list (make-dag-access 3 'all)) (list (make-dag-access 4 'all)) #f))
            (n2 (make-dag-node (list (make-dag-access 2 'all) (make-dag-access 4 'all))
                               (list (make-dag-access 5 'all)) #f)))
        (check (dag-region-overlap? 'cold 'hot) => #f)
        (check (dag-mutable-device-handle? 1) => #t)
        (check (dag-concurrent-profitable? 4 1 10) => #t)
        (check (dual-norm-merge-fusion-admissible? 1 1 10 11 12 #t #t) => #t)
        (let-values (((lvls maxl) (dag-compute-body-aligned-levels (vector n0 n1 n2))))
          (check maxl => 1)
          (check (s32vector-ref lvls 0) => 0)
          (check (s32vector-ref lvls 1) => 0)
          (check (s32vector-ref lvls 2) => 1)))
      ;; 3. tile-op-mixins + tile-op-contracts-and-schedules
      (check (eq? (resolve-precision-mixin 'fp32-zero-ulp) Fp32ZeroUlp.) => #t)
      (check (eq? (resolve-schedule-profile-proto 'narrow-verify-16-pad8) NarrowVerify16Pad8Schedule.) => #t)
      (check (eq? (resolve-quantizer-proto 'q6_k) QuantQ6_K.) => #t)
      (check (eq? (resolve-epilogue-proto 'swiglu) SwiGluEpilogue.) => #t)
      (check (.@ NarrowVerify16Pad8Schedule. bm) => 16)
      (displayln "[GATE-E] vyzo-split-parity=OK"))))
