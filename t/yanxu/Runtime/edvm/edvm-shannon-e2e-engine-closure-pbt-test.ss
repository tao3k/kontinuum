;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Real Multi-Layer Inference-Engine Closure PBT Suite (`SEEC-1..4`):
;;; Verifies direct integration of `Runtime.Edvm` & `Std.Contracts` Shannon POO
;;; contracts inside the production serving backbone (`execution-engine-protos`,
;;; `forward-kernels`, `execution-engine-batch`, `execution-engine`, `execution-policy`)
;;; with ZERO wrapper/orchestrator classes over pure Shannon POO contracts:
;;;   1. `SEEC-4`: `ExecutionEngineProto.` + `EdvmManifoldPolicyProto.` Shannon POO
;;;      contract inheritance & `engine-contract-admissible?` + cross-silicon dispatch;
;;;   2. `SEEC-2`: Monotonic-softcap `0-ULP` Vocab-Quotient LM-Head exact argmax,
;;;      fail-closed grammar `vocab-bitset` & `want-logits?`, and `DRed`-fenced MoE observer;
;;;   3. `SEEC-1`: Side-effect-sound `SRFI-226` Single-Flight Coalescing (`K -> 1`),
;;;      refutation of blind cross-sequence mutable coalescing (KV preserved at `pos+1`),
;;;      and epoch/retraction-fenced `L0` Epistemic Morphism TLB short-circuit (`0` wakes);
;;;   4. `SEEC-3`: Live `LeanPoo` `FormalProofKernelCap.` proof-carrying quiescent
;;;      `inference-coordinator-hotswap-certified!` + async CAS tickets + sticky destroy.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/rate-distortion
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/silicon-channel
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/execution-policy)

(export edvm-shannon-e2e-engine-closure-pbt-test)

(def (%make-test-gqa-moe-model)
  ;; Real 2-layer GQA-MoE model (`hdim=16`, `4` heads, `2` KV heads, `4` experts, `topk=2`, `vsz=192`)
  (let* ((m   (model-create-gqa-moe 2 16 4 2 1 4 2 16 8 192 8 20261227))
         (lmh (model-prop m 'lm-head)))
    ;; Shape LM-Head into realistic trained Zipfian/clustered semantic geometry:
    ;; hot shortlist rows [0..15] carry full semantic gain, while cold tail rows [16..191]
    ;; sit in tight 8-axis semantic clusters (preserving full deterministic diversity).
    (let lp ((v 16))
      (when (fx< v 192)
        (let ((axis (fxmodulo v 16))
              (off  (fx* v 16)))
          (let jlp ((j 0))
            (when (fx< j 16)
              (let ((base (if (fx= j axis) 0.12 0.0)))
                (f32vector-set! lmh (fx+ off j)
                  (fl+ base (fl* 0.02 (f32vector-ref lmh (fx+ off j))))))
              (jlp (fx+ j 1)))))
        (lp (fx+ v 1))))
    ;; Enable strictly monotone final logit softcap (`SEEC-2a`)
    (model-set-prop! m 'final-logit-softcap 30.0)
    m))

(def (%make-test-arena m)
  (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))

(def edvm-shannon-e2e-engine-closure-pbt-test
  (test-suite "EDVM Shannon-Contract E2E Execution-Engine Closure (SEEC-1..4)"

    (test-case "SEEC-4: Live ExecutionEngineProto. & EdvmManifoldPolicyProto. inherit Std.Contracts Shannon POO mixins"
      (let* ((m     (%make-test-gqa-moe-model))
             (arena (%make-test-arena m))
             (eng   (engine-create "cpu" m arena 16 64)))
        (check (engine-instance? eng) => #t)
        ;; Tracked CLOS-MOP `contract-and` enforces BOTH refcount-safe plan liveness AND ThermodynamicContinuumMixin!
        (check (engine-contract-admissible? eng 'e2e-audit) => #t)
        (check (rate-distortion-contract-valid? eng) => #t)
        (check (rate-distortion-contract-valid? EdvmManifoldPolicyProto.) => #t)
        (check (engine-contract-admissible? EdvmManifoldPolicyProto. 'e2e-audit) => #t)
        ;; Shannon First Law + Asymmetric Silicon Channel dispatch directly on live `eng`
        (check (.call eng entropy-stratum 39322 #t 400) => 'ultra-calm)
        (check (fl= (.call eng shannon-compression-gain 1024 256) 4.0) => #t)
        (let ((v-narrow (inference-coordinator-shannon-dispatch eng 2))
              (v-wide   (inference-coordinator-shannon-dispatch eng 32))
              (pp       (.call eng plan-pingpong-superwave 6 4096 8192 4096)))
          (check (silicon-channel-verdict-compute-channel v-narrow) => 'asymmetric-vector-or-amx)
          (check (silicon-channel-verdict-compute-channel v-wide)   => 'ping-pong-matrix-or-cube)
          (check (pingpong-sram-plan-admissible-zero-hbm? pp) => #t)
          (check (pingpong-sram-plan-superwave-hbm-bytes pp) => 0))
        ;; Cross-silicon concrete prototypes inherit Hopper / DaVinci Shannon channels natively
        (check (.@ CudaExecutionEngineProto. sram-budget-bytes) => 233472)
        (check (.@ AscendExecutionEngineProto. sram-budget-bytes) => 180224)
        (check (.@ CudaExecutionEngineProto. tile-row-granularity) => 16)
        (check (.@ AscendExecutionEngineProto. tile-row-granularity) => 16)
        (engine-destroy! eng)))

    (test-case "SEEC-2: Monotonic-softcap 0-ULP Vocab-Quotient LM-Head, fail-closed grammar/logits, & DRed-fenced MoE observer"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((m       (%make-test-gqa-moe-model))
                   (arena   (%make-test-arena m))
                   (eng     (engine-create "cpu" m arena 8 64))
                   (seq-ref (emmu-seq-create arena 8))
                   (seq-vq  (emmu-seq-create arena 8))
                   (mf      (create-edvm-seq-manifold 64 4))
                   (bank    (oestm-bank-create 16 8))
                   (moe-log '())
                   (bc-ref  (batch-ctx-create m 8 64))
                   (bc-vq   (batch-ctx-create m 8 64)))
              (attach-edvm-manifold! seq-vq mf)
              (edvm-manifold-set-moe-coroute-observer!
                mf (lambda (cid lslot experts dep pep)
                     (set! moe-log (cons (list cid lslot experts dep pep) moe-log))))
              ;; 1. Dense baseline (no Vocab-Quotient index, want-logits=1) across 4 decode steps
              (let ((ref-toks '())
                    (ref-fnvs '()))
                (let lp ((p 0) (tok 3))
                  (when (fx< p 4)
                    (batch-reset! bc-ref)
                    (batch-push-unmasked-ex! bc-ref seq-ref p tok 1)
                    (check (engine-batch-exec! eng bc-ref 1 1) => 1)
                    (let ((nt  (batch-result-token bc-ref 0))
                          (fnv (engine-batch-logits-fnv64 eng 0)))
                      (set! ref-toks (cons nt ref-toks))
                      (set! ref-fnvs (cons fnv ref-fnvs))
                      (lp (fx+ p 1) nt))))
                (set! ref-toks (reverse ref-toks))
                (set! ref-fnvs (reverse ref-fnvs))
                ;; 2. Attach Vocab-Quotient index with hot shortlist [0..15] + greedy winners
                (let ((vq (model-attach-vocab-quotient!
                            m (append ref-toks '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)) 24)))
                  (check (vocab-quotient-index? vq) => #t)
                  (vocab-quotient-reset-stats! vq)
                  ;; Run with want-logits=0 and unmasked -> triggers 0-ULP Vocab-Quotient!
                  (let ((vq-toks '()))
                    (let lp ((p 0) (tok 3))
                      (when (fx< p 4)
                        (batch-reset! bc-vq)
                        (batch-push-unmasked-ex! bc-vq seq-vq p tok 0)
                        (check (engine-batch-exec! eng bc-vq 1 1) => 1)
                        (let ((nt (batch-result-token bc-vq 0)))
                          (set! vq-toks (cons nt vq-toks))
                          (lp (fx+ p 1) nt))))
                    (check (reverse vq-toks) => ref-toks)
                    (let ((st (vocab-quotient-index-stats vq)))
                      (check (fx> (cdr (assq 'rows-skipped st)) 0) => #t)
                      (check (fl> (cdr (assq 'row-reduction-pct st)) 70.0) => #t)))
                  ;; Real MoE Top-K routing observer fired for active clause 0 across 4 steps * 2 layers
                  (check (fx= (length moe-log) 8) => #t)
                  ;; 3. Fail-closed under grammar mask: forbid the greedy winner -> must pick allowed token!
                  (let* ((forbid-tok (car ref-toks))
                         (allowed    (if (fx= forbid-tok 11) 12 11))
                         (bs         (vocab-bitset-create 192)))
                    (vocab-bitset-allow! bs allowed)
                    (batch-reset! bc-vq)
                    (batch-push-ex! bc-vq seq-vq 4 3 bs 0)
                    (check (engine-batch-exec! eng bc-vq 1 1) => 1)
                    (check (batch-result-token bc-vq 0) => allowed))
                  ;; 4. Fail-closed under want-logits=1: returns full logits & exact FNV64!
                  (let ((seq-wl (emmu-seq-create arena 8)))
                    (batch-reset! bc-vq)
                    (batch-push-unmasked-ex! bc-vq seq-wl 0 3 1)
                    (check (engine-batch-exec! eng bc-vq 1 1) => 1)
                    (check (batch-result-token bc-vq 0) => (car ref-toks))
                    (check (engine-batch-logits-fnv64 eng 0) => (car ref-fnvs)))
                  ;; 5. Shared OESTM -> DRed defeat blocks zombie MoE co-routing on retracted clause 1!
                  (edvm-manifold-set-active-clause! mf 1 #b11)
                  (let ((prev-cnt (length moe-log))
                        (verdict  (edvm-manifold-sync-oestm-dred! mf bank '(0) 1)))
                    (check (oestm-commit-verdict-committed? verdict) => #t)
                    (check (edvm-manifold-clause-retracted? mf 1) => #t)
                    (check (edvm-seq-manifold-dred-epoch mf) => 1)
                    (batch-reset! bc-vq)
                    (batch-push-unmasked-ex! bc-vq seq-vq 5 3 0)
                    (check (engine-batch-exec! eng bc-vq 1 0) => 1)
                    ;; ZERO zombie MoE co-route stagings for retracted clause 1!
                    (check (length moe-log) => prev-cnt))))
              (engine-destroy! eng))))))

    (test-case "SEEC-1: Side-effect-sound SRFI-226 Single-Flight Coalescing (K->1), mutable cross-seq isolation, & L0 TLB epoch fence"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((m     (%make-test-gqa-moe-model))
                   (arena (%make-test-arena m))
                   (eng   (engine-create "cpu" m arena 16 64))
                   (seq-p (emmu-seq-create arena 8))
                   (mf-p  (create-edvm-seq-manifold 64 4))
                   (tlb   (l0-morphism-tlb-create capacity: 16 trust-ceiling: 16 tau-cert-mnats: 105))
                   (lanes (vector 1 -1 1 -1 1 -1 1 -1))
                   (bc    (batch-ctx-create m 16 64)))
              (attach-edvm-manifold! seq-p mf-p)
              (edvm-manifold-set-l0-tlb! mf-p tlb)
              ;; Reference token at (pos=0, tok=7)
              (batch-reset! bc)
              (batch-push-unmasked-ex! bc seq-p 0 7 0)
              (check (engine-batch-exec! eng bc 1 0) => 1)
              (let ((ref-tok (batch-result-token bc 0)))
                ;; A. 8 identical read-only probes coalesce into 1 leader wave + 7 followers (`0-ULP` parity)
                (batch-reset! bc)
                (let lp ((k 0))
                  (when (fx< k 8)
                    (batch-push-probe-ex! bc seq-p 0 7 #f 0 #t #f #f)
                    (lp (fx+ k 1))))
                (check (engine-batch-exec! eng bc 1 0) => 8)
                (check (batch-sf-leader-waves bc) => 1)
                (check (batch-sf-coalesced-followers bc) => 7)
                (let lp ((k 0))
                  (when (fx< k 8)
                    (check (batch-result-token bc k) => ref-tok)
                    (lp (fx+ k 1))))
                ;; B. `SEEC-1-REFUTE`: Two distinct MUTABLE sequences (`read-only?=#f`) MUST NOT coalesce,
                ;;    so BOTH write KV at pos=0 and yield identical 0-ULP output at pos=1!
                (let ((seq-m1 (emmu-seq-create arena 8))
                      (seq-m2 (emmu-seq-create arena 8))
                      (bc-m   (batch-ctx-create m 8 64)))
                  (batch-reset! bc-m)
                  (batch-push-unmasked-ex! bc-m seq-m1 0 7 0)
                  (batch-push-unmasked-ex! bc-m seq-m2 0 7 0)
                  (check (engine-batch-exec! eng bc-m 1 0) => 2)
                  (check (batch-sf-coalesced-followers bc-m) => 0)
                  (check (batch-result-token bc-m 0) => ref-tok)
                  (check (batch-result-token bc-m 1) => ref-tok)
                  ;; Step pos=1 on both mutable sequences must match bit-for-bit!
                  (batch-reset! bc-m)
                  (batch-push-unmasked-ex! bc-m seq-m1 1 ref-tok 1)
                  (batch-push-unmasked-ex! bc-m seq-m2 1 ref-tok 1)
                  (check (engine-batch-exec! eng bc-m 1 1) => 2)
                  (check (batch-result-token bc-m 0) => (batch-result-token bc-m 1))
                  (check (engine-batch-logits-fnv64 eng 0) => (engine-batch-logits-fnv64 eng 1)))
                ;; C. Epoch-fenced `L0` Morphism TLB short-circuit (`0` forward layers) + stale-epoch fail-closed!
                (l0-morphism-tlb-install!
                  tlb 'route-q0 lanes 0 0 42 #t (lambda (_arg) ref-tok))
                (let ((bc-l0 (batch-ctx-create m 8 64)))
                  (batch-reset! bc-l0)
                  (batch-push-probe-ex! bc-l0 seq-p 0 7 #f 0 #t 'route-q0 lanes)
                  (check (engine-batch-exec! eng bc-l0 1 0) => 1)
                  (check (batch-l0-short-circuits bc-l0) => 1)
                  (check (batch-result-token bc-l0 0) => ref-tok)
                  ;; Bump plasticity epoch -> stale L0 entry MUST fail closed (not increment short-circuits)!
                  (edvm-manifold-bump-plasticity-epoch! mf-p)
                  (batch-reset! bc-l0)
                  (batch-push-probe-ex! bc-l0 seq-p 0 7 #f 0 #t 'route-q0 lanes)
                  (check (engine-batch-exec! eng bc-l0 1 0) => 1)
                  (check (batch-l0-short-circuits bc-l0) => 1)
                  (check (batch-result-token bc-l0 0) => ref-tok)))
              (engine-destroy! eng))))))

    (test-case "SEEC-3: Live LeanPoo proof-carrying quiescent hotswap, async CAS tickets, TOCTOU rejection, & sticky destroy"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((m       (%make-test-gqa-moe-model))
                   (arena   (%make-test-arena m))
                   (eng     (engine-create "cpu" m arena 8 64))
                   (seq     (emmu-seq-create arena 8))
                   (bc      (batch-ctx-create m 8 64))
                   (obl-h   (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                   (recipe  "kontinuum:shannon-e2e:plan-gen2")
                   (digest  (leanpoo-ffi-hash128-hex recipe))
                   (pid0    (engine-active-plan-id eng)))
              ;; 1. Submit async ticket -> inflight == 1 -> mid-wave swap MUST reject!
              (batch-reset! bc)
              (batch-push-unmasked-ex! bc seq 0 5 0)
              (let ((tk (engine-batch-submit-async! eng bc 1 0)))
                (check (exec-ticket? tk) => #t)
                (check (engine-inflight-slots eng) => 1)
                (let ((v-mid (inference-coordinator-hotswap-certified!
                               eng 'epistemic 2 1 recipe digest obl-h #b00001 #b00001 #b11111)))
                  (check (cdr (assq 'admitted? v-mid)) => #f)
                  (check (cdr (assq 'reason v-mid)) => 'midwave-non-quiescent-rejected))
                ;; Await async ticket -> inflight drops to 0 cleanly
                (check (engine-batch-await! eng tk bc) => 1)
                (check (engine-inflight-slots eng) => 0))
              ;; 2. TOCTOU tampered digest MUST reject
              (let ((v-bad (inference-coordinator-hotswap-certified!
                             eng 'epistemic 2 1 recipe "deadbeef-tampered" obl-h #b00001 #b00001 #b11111)))
                (check (cdr (assq 'admitted? v-bad)) => #f)
                (check (cdr (assq 'reason v-bad)) => 'toctou-digest-rejected))
              ;; 3. Unclosed LeanPoo obligation MUST reject (`1/5` pending not discharged)
              (let ((v-unc (inference-coordinator-hotswap-certified!
                             eng 'epistemic 2 1 recipe digest obl-h #b00001 0 #b11111)))
                (check (cdr (assq 'admitted? v-unc)) => #f)
                (check (cdr (assq 'reason v-unc)) => 'obligation-closure-failed))
              ;; 4. Certified quiescent `1/5` closePending swap commits & preserves 3-way plan conservation!
              (let ((v-ok (inference-coordinator-hotswap-certified!
                            eng 'cold-novelty 2 0 recipe digest obl-h #b00001 #b00001 #b11111)))
                (check (cdr (assq 'admitted? v-ok)) => #t)
                (check (cdr (assq 'reason v-ok)) => 'certified-quiescent-hotswap-committed)
                (check (cdr (assq 'pending-mask v-ok)) => #b00001)
                (check (cdr (assq 'cert-mask v-ok)) => #b11111)
                (check (not (fx= (engine-active-plan-id eng) pid0)) => #t)
                (check (fx= (engine-plans-created eng)
                            (fx+ 1 (fx+ (engine-retired-pinned-plans eng) (engine-plans-reclaimed eng))))
                       => #t))
              ;; 5. Sticky destroy fence: post-destroy certified swap rejected, 0 leaked plans!
              (engine-destroy! eng)
              (let ((cr-before (engine-plans-created eng))
                    (v-dead    (inference-coordinator-hotswap-certified!
                                 eng 'epistemic 2 1 recipe digest obl-h #b00001 #b00001 #b11111)))
                (check (cdr (assq 'admitted? v-dead)) => #f)
                (check (cdr (assq 'reason v-dead)) => 'engine-destroyed-rejected)
                (check (engine-plans-created eng) => cr-before)
                (check (engine-plans-created eng) => (engine-plans-reclaimed eng))))))))))
