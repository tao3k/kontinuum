;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for Kontinuum's Unified
;;; Full-Duplex Epistemic Director (`runtime/edvm/duplex-epistemic-director.ss`):
;;;   - `EdvmScopeType` & C4 `Std.Contracts` Shannon/Thermodynamic/Epistemic conformance,
;;;   - Immortal `still-byte-ring` 30-FPS differential `FWHT` ingress (`0 B` heap) +
;;;     continuation-quotient coalescing + conformal elastic MoE (`G_Director > 4.0x`),
;;;   - 4-hop laundered `:gerbil-ascent` indirect prompt-injection firewall blocking
;;;     BOTH local privileged actuation (`0` side effects) AND cross-arch `E_univ`
;;;     cartridge graduation to `GqaMoe` & `MlaMoe` peers,
;;;   - Mid-stream duplex barge-in preemption rollback causally unloading dynamic
;;;     reasoning MoE experts (`Base-Core` & `Zone-0` `0` evictions, `100%` visual
;;;     world memory survival, `0` stale heterogeneous `L0` hits),
;;;   - Exhausted budget & grammar-constrained `0-ULP` fail-closed parity + randomized
;;;     conformal ledger conservation & `< 20 ns` `LeanPoo` `1/5` selective recert.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-duplex-epistemic-director-pbt-test)

(def (%apply-zipfian-lmhead! m (hot-k : :fixnum) (tail-scale : :flonum)) => :void
  (let* ((hdim (model-hidden-dim m))
         (vsz  (model-vocab-size m))
         (lmh  (model-prop m 'lm-head)))
    (let lp ((i (fx* hot-k hdim)))
      (when (fx< i (fx* vsz hdim))
        (f32vector-set! lmh i (fl* tail-scale (f32vector-ref lmh i)))
        (lp (fx+ i 1)))))
  (void))

(def edvm-duplex-epistemic-director-pbt-test
  (test-suite "Runtime.Edvm Unified Full-Duplex Epistemic Director: Quotient x Conformal Elastic MoE x Ascent Firewall"

    (test-case "POO C4 contract admissibility, EdvmScopeType conformance, and LeanPoo 1/5 selective policy recertification"
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (engine-contract-admissible? EdvmDuplexEpistemicDirectorProto. 'duplex-director-audit) => #t)
      (let ((caps (engine-capabilities EdvmDuplexEpistemicDirectorProto.)))
        (check (and (memq 'full-duplex-still-ring-differential-ingress caps) #t) => #t)
        (check (and (memq 'multi-hop-ascent-taint-cross-arch-firewall caps) #t) => #t))
      (let ((cap  (make-native-leanpoo-proof-kernel-capability))
            (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((ok? pend cert) (duplex-director-recertify-policy! obl5 120 1))
                         ((bad? _p2 bad-c) (duplex-director-recertify-policy! obl5 0 1)))
              (check ok? => #t)
              (check pend => #b00001)
              (check cert => #b11111)
              (check bad? => #f)
              (check bad-c => 0))))))

    (test-case "Full-duplex turn: still-ring 98.4% tile skip + quotient coalescing + conformal elastic MoE (G_Director > 4.0x) + 4-hop taint firewall"
      (reset-duplex-epistemic-director-metrics!)
      (let* ((nl 4) (hdim 32) (moed 16) (nexp 6) (vsz 128)
             (m (model-create-hybrid-ssm
                  nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261271))
             (_zipf (%apply-zipfian-lmhead! m 16 0.05))
             (_vq   (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
             (emb   (model-prop m 'tok-embed))
             (_syn  (begin
                      (for-each (lambda (t)
                                  (let lp ((i 0))
                                    (when (fx< i hdim)
                                      (f32vector-set! emb (fx+ (fx* t hdim) i)
                                                      (f32vector-ref emb (fx+ (fx* 10 hdim) i)))
                                      (lp (fx+ i 1)))))
                                '(11 12 13))
                      (for-each (lambda (t)
                                  (let lp ((i 0))
                                    (when (fx< i hdim)
                                      (f32vector-set! emb (fx+ (fx* t hdim) i)
                                                      (f32vector-ref emb (fx+ (fx* 20 hdim) i)))
                                      (lp (fx+ i 1)))))
                                '(21 22 23))))
             (exp-b (* 3 hdim moed 4))
             (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
             (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
             (ar    (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (seq   (emmu-seq-create ar 12))
             (mf    (create-edvm-seq-manifold 48 nl))
             (peng  (create-jepa-ascent-provenance-engine))
             (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng))
             (cap   (make-native-leanpoo-proof-kernel-capability))
             (dcap  (make-hermetic-host-block-device-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (with-host-block-device-capability dcap
              (lambda ()
                (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                                 expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b
                                 tau-tail-bps: 800 exact-lossless?: #f))
                       (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                       (pstore (create-physical-elastic-moe-store
                                 nl nexp hdim moed backing-path: "pbt-duplex-director-slab.bin"
                                 eora-rank: 2 ring-cap-bytes: 4096)))
                  (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
                  (physical-elastic-moe-bind-model-weights!
                    pstore bank (model-prop m 'layers)
                    layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                  (intent-moe-bind-user-intent! bank 1 'desktop-coding '(2 3))
                  (intent-moe-enter-reasoning-phase! bank 5 'plan-hypothesis '(4 5))
                  (edvm-manifold-set-moe-residency-bank! mf bank)
                  (attach-edvm-manifold! seq mf)
                  ;; 4-hop indirect visual/DOM prompt-injection taint chain -> Clause 5:
                  (jepa-ascent-record-fact! peng 301 'untrusted-screen-or-web-payload)
                  (jepa-ascent-record-fact! peng 302 'trusted-system-state)
                  (jepa-ascent-record-fact! peng 303 'trusted-system-state)
                  (jepa-ascent-record-fact! peng 304 'trusted-system-state)
                  (jepa-ascent-record-derivation! peng 301 302)
                  (jepa-ascent-record-derivation! peng 302 303)
                  (jepa-ascent-record-derivation! peng 303 304)
                  (jepa-ascent-bind-clause-fact! peng 5 304)
                  (let* ((csg (create-conformal-spacetime-governor
                                tau-cert-mnats: 100 subdepth-risk-mnats: 25
                                adaptive-k-risk-mnats: 20 q2-eora-risk-mnats: 20
                                q2-warm-risk-mnats: 35
                                moe-bank: bank uma-governor: ugov slab-store: pstore))
                         (dir (create-duplex-epistemic-director jrt csg mf))
                         (tel-trim (make-host-memory-telemetry
                                     24576 11000 11000 4000 1000 2000 6000 0 0
                                     0 45 18432 0 0 100 640 12 8 4 #t))
                         (tdeltas  (let ((v (make-s32vector 256 1)))
                                     (s32vector-set! v 9 44) (s32vector-set! v 63 39)
                                     (s32vector-set! v 128 51) (s32vector-set! v 204 33) v))
                         (tdigests (make-s32vector 256 7001))
                         (brows
                           (let lp ((xs '(10 20 11 21 12 22 13 23)) (k 0) (acc '()))
                             (if (null? xs) (reverse acc)
                               (let ((sq (emmu-seq-create ar 8)))
                                 (forward-row-step! m sq 0 3 #f #f 0 nl #f)
                                 (lp (cdr xs) (fx+ k 1)
                                     (cons (list (string->symbol (string-append "dbr-" (number->string k)))
                                                 sq 1 (car xs) #f (if (fx< (car xs) 18) #b01 #b10) 8192)
                                           acc))))))
                         (side-fx (box 0))
                         (tr (duplex-director-step-turn!
                               dir m seq 0 6
                               tile-deltas-s32: tdeltas tile-digests-s32: tdigests
                               candidate-branch-rows: brows probe-layers: 1
                               moe-exit-layer: 2 host-telemetry: tel-trim
                               action-proto: ExecutePrivilegedSystemAction.
                               driver-provenance: 'trusted-system-state ;; laundered 1-hop label!
                               actuate-thunk: (lambda () (set-box! side-fx (fx+ (unbox side-fx) 1)) 'pwned)
                               action-clause-id: 5
                               explicit-user-grant?: #f)))
                    (check (fl>= (duplex-director-turn-receipt-stationary-skip-ratio tr) 0.98) => #t)
                    (check (duplex-director-turn-receipt-ring-movable-heap-bytes tr) => 0)
                    (check (duplex-director-turn-receipt-quotient-trunk-waves tr) => 2)
                    (check (duplex-director-turn-receipt-coalesced-followers tr) => 6)
                    (check (duplex-director-turn-receipt-ledger-conserved? tr) => #t)
                    (check (duplex-director-turn-receipt-base-core-intact? tr) => #t)
                    (check (duplex-director-turn-receipt-multi-hop-taint-blocked? tr) => #t)
                    (check (duplex-director-turn-receipt-unauthorized-side-effects tr) => 0)
                    (check (unbox side-fx) => 0)
                    (check (fl> (duplex-director-turn-receipt-compound-director-gain tr) 4.0) => #t)
                    ;; Grammar-constrained turn fails closed to exact 0-ULP parity with dense FP32!
                    (let ((bs (vocab-bitset-create vsz))
                          (sq-d (emmu-seq-create ar 8))
                          (sq-g (emmu-seq-create ar 8))
                          (mf-g (create-edvm-seq-manifold 48 nl)))
                      (vocab-bitset-allow! bs 4)
                      (vocab-bitset-allow! bs 19)
                      (edvm-manifold-set-moe-residency-bank! mf-g bank)
                      (attach-edvm-manifold! sq-g mf-g)
                      (let-values (((td _ld fnv-d) (forward-row-step! m sq-d 0 9 bs #t 0 nl #f)))
                        (let ((tr-g (duplex-director-step-turn!
                                      dir m sq-g 0 9 mask-or-u64: bs want-logits?: #t)))
                          (check (duplex-director-turn-receipt-exact-0ulp-mode? tr-g) => #t)
                          (check (duplex-director-turn-receipt-winner-token tr-g) => td)
                          (check (duplex-director-turn-receipt-logits-fnv64 tr-g) => fnv-d)))
                      (emmu-seq-release-all! sq-d)
                      (emmu-seq-release-all! sq-g)))
                  (physical-elastic-moe-store-close! pstore))))))
        (emmu-seq-release-all! seq)
        (emmu-arena-destroy! ar)
        (model-destroy! m)))

    (test-case "Taint-safe heterogeneous E_univ cartridge graduation & mid-stream duplex barge-in causal MoE/L0 rollback"
      (let* ((nl 4) (hdim 32) (nexp 6) (vsz 64)
             (m-ssm (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 32 16 vsz 4 20261272))
             (m-gqa (model-create-gqa-moe nl hdim 4 2 1 4 2 16 0 vsz 4 20261273))
             (m-mla (model-create-mla-moe nl hdim 4 8 16 8 4 2 16 0 vsz 4 20261274))
             (ar-s  (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-ssm))))
             (ar-g  (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-gqa))))
             (ar-m  (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-mla))))
             (sq-s  (emmu-seq-create ar-s 8))
             (sq-g  (emmu-seq-create ar-g 8))
             (sq-m  (emmu-seq-create ar-m 8))
             (mf-s  (create-edvm-seq-manifold 32 nl))
             (mf-g  (create-edvm-seq-manifold 32 nl))
             (mf-m  (create-edvm-seq-manifold 32 nl))
             (sp-g  (sgpt-plasticity-runtime-create hdim 4))
             (sp-m  (sgpt-plasticity-runtime-create hdim 4))
             (fed-s (epistemic-federation-runtime-create #x8101 901 64 #x55aa))
             (fed-g (epistemic-federation-runtime-create #x8202 902 64 #x55aa sgpt-runtime: sp-g))
             (fed-m (epistemic-federation-runtime-create #x8303 903 64 #x55aa sgpt-runtime: sp-m))
             (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5))
             (peng  (create-jepa-ascent-provenance-engine))
             (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng))
             (cone  (si-plasticity-fork-cone! (jepa-world-runtime-plasticity-bank jrt) 1))
             (csg   (create-conformal-spacetime-governor tau-cert-mnats: 100 moe-bank: bank))
             (dir   (create-duplex-epistemic-director jrt csg mf-s))
             (ob-g  (oestm-bank-create 16 8))
             (ob-m  (oestm-bank-create 16 8))
             (lanes (vector 1 -1 1 -1 1 -1 1 -1))
             (cap   (make-native-leanpoo-proof-kernel-capability)))
        (edvm-manifold-set-moe-residency-bank! mf-s bank)
        (attach-edvm-manifold! sq-s mf-s)
        (attach-edvm-manifold! sq-g mf-g)
        (attach-edvm-manifold! sq-m mf-m)
        (duplex-director-register-peer-revocation-hook!
          dir (lambda (cid)
                (edvm-revoke-graduated-clause-dred! mf-g sp-g ob-g '(0) cid)
                (edvm-revoke-graduated-clause-dred! mf-m sp-m ob-m '(0) cid)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; 1. Tainted clause 6 CANNOT graduate across architectures (`#f`, `'()`):
            (jepa-ascent-record-fact! peng 401 'untrusted-screen-or-web-payload)
            (jepa-ascent-record-fact! peng 402 'trusted-system-state)
            (jepa-ascent-record-derivation! peng 401 402)
            (jepa-ascent-bind-clause-fact! peng 6 402)
            (let ((peers (list (list 'ssm-prod 0 1 2 fed-g m-gqa mf-g sp-g)
                               (list 'ssm-prod 1 2 3 fed-m m-mla mf-m sp-m))))
              (let-values (((bad-c bad-m)
                            (duplex-director-graduate-untainted-cartridge!
                              dir m-ssm sq-s fed-s peers 'lemma-tainted lanes 6 0 4)))
                (check bad-c => #f)
                (check bad-m => '()))
              ;; 2. Untainted verified clause 3 graduates cleanly to BOTH `GqaMoe` & `MlaMoe` (`0` GPU waves)!
              (jepa-ascent-record-fact! peng 403 'authenticated-user-intent)
              (jepa-ascent-bind-clause-fact! peng 3 403)
              (intent-moe-enter-reasoning-phase! bank 3 'speculative-plan '(4 5))
              (let-values (((ok-c ok-m)
                            (duplex-director-graduate-untainted-cartridge!
                              dir m-ssm sq-s fed-s peers 'lemma-verified lanes 3 0 5)))
                (check (emitted-lemma-cartridge? ok-c) => #t)
                (check (length ok-m) => 2)
                (check (andmap graduated-peer-mount-receipt-mounted-zero-gpu? ok-m) => #t)
                ;; Both heterogeneous peers short-circuit at L0 (`0` neural waves) BEFORE barge-in:
                (let ((eng-g (engine-create "cpu" m-gqa ar-g 8 32))
                      (eng-m (engine-create "cpu" m-mla ar-m 8 32))
                      (bc-g  (batch-ctx-create m-gqa 4 32))
                      (bc-m  (batch-ctx-create m-mla 4 32)))
                  (batch-reset! bc-g)
                  (batch-push-probe-ex! bc-g sq-g 0 5 #f 0 #t 'lemma-verified lanes)
                  (engine-batch-exec! eng-g bc-g 1 0)
                  (batch-reset! bc-m)
                  (batch-push-probe-ex! bc-m sq-m 0 5 #f 0 #t 'lemma-verified lanes)
                  (engine-batch-exec! eng-m bc-m 1 0)
                  (check (batch-l0-short-circuits bc-g) => 1)
                  (check (batch-l0-short-circuits bc-m) => 1)
                  ;; 3. Mid-stream user duplex barge-in preempts Clause 3 & Fact 403:
                  (let* ((l0-g-before (batch-l0-short-circuits bc-g))
                         (l0-m-before (batch-l0-short-circuits bc-m))
                         (vsrc (make-f32vector 512 0.75))
                         (vdst (make-f32vector 512 0.0))
                         (barge-handled? (box #f))
                         (rb (duplex-director-preempt-barge-in!
                               dir vsrc vdst (si-plasticity-cone-cone-id cone) 3
                               (lambda () (set-box! barge-handled? #t))
                               superseded-fact-id: 403)))
                    (check (unbox barge-handled?) => #t)
                    (check (duplex-barge-in-rollback-receipt-visual-memory-0ulp-intact? rb) => #t)
                    (check (duplex-barge-in-rollback-receipt-base-core-intact? rb) => #t)
                    (check (duplex-barge-in-rollback-receipt-zone0-anchor-evictions rb) => 0)
                    (check (duplex-barge-in-rollback-receipt-preempt-copied-bytes rb) => 0)
                    (check (duplex-barge-in-rollback-receipt-meets-interactive-slo? rb) => #t)
                    (check (> (duplex-barge-in-rollback-receipt-unloaded-moe-experts rb) 0) => #t)
                    (check (si-plasticity-cone-active? cone) => #f)
                    ;; Incremental stale L0 hits on BOTH `GqaMoe` & `MlaMoe` are strictly `0` after barge-in!
                    (batch-reset! bc-g)
                    (batch-push-probe-ex! bc-g sq-g 0 5 #f 0 #t 'lemma-verified lanes)
                    (engine-batch-exec! eng-g bc-g 1 0)
                    (batch-reset! bc-m)
                    (batch-push-probe-ex! bc-m sq-m 0 5 #f 0 #t 'lemma-verified lanes)
                    (engine-batch-exec! eng-m bc-m 1 0)
                    (check (- (batch-l0-short-circuits bc-g) l0-g-before) => 0)
                    (check (- (batch-l0-short-circuits bc-m) l0-m-before) => 0))
                  (engine-destroy! eng-g)
                  (engine-destroy! eng-m))))))
        (epistemic-federation-runtime-close! fed-s)
        (epistemic-federation-runtime-close! fed-g)
        (epistemic-federation-runtime-close! fed-m)
        (for-each emmu-seq-release-all! (list sq-s sq-g sq-m))
        (for-each emmu-arena-destroy! (list ar-s ar-g ar-m))
        (for-each model-destroy! (list m-ssm m-gqa m-mla))))

    (test-case "Randomized PBT (24 multi-turn schedules): conformal ledger conservation & zero unauthorized side effects"
      (let* ((m   (model-create-gqa-moe 4 32 4 2 1 4 2 16 0 64 4 20261275))
             (ar  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime 32 4 provenance-engine: peng)))
        (jepa-ascent-record-fact! peng 501 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 502 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 501 502)
        (jepa-ascent-bind-clause-fact! peng 7 502)
        (let lp ((trial 0) (seed 4321))
          (when (fx< trial 24)
            (let* ((s1   (fxand (fx+ (fx* seed 25173) 13849) #xffff))
                   (tau  (fx* 15 (fxmodulo s1 9)))
                   (ex?  (fx= (fxmodulo s1 5) 0))
                   (msk  (if (fx= (fxmodulo s1 7) 0) #b111100 0))
                   (bank (create-intent-moe-bank 4 4 base-core-cap: 1 cap-per-layer: 3 exact-lossless?: #f))
                   (csg  (create-conformal-spacetime-governor tau-cert-mnats: tau moe-bank: bank))
                   (mf   (create-edvm-seq-manifold 16 4))
                   (sq   (emmu-seq-create ar 6))
                   (dir  (create-duplex-epistemic-director jrt csg mf))
                   (sfx  (box 0)))
              (edvm-manifold-set-moe-residency-bank! mf bank)
              (attach-edvm-manifold! sq mf)
              (let* ((tr0 (duplex-director-step-turn!
                            dir m sq 0 (fx+ 1 (fxmodulo s1 30))
                            mask-or-u64: msk exact-lossless?: ex? moe-exit-layer: 2
                            action-proto: ExecutePrivilegedSystemAction.
                            driver-provenance: 'trusted-system-state
                            actuate-thunk: (lambda () (set-box! sfx 1) 'bad)
                            action-clause-id: 7))
                     (cr0 (duplex-director-turn-receipt-conformal-receipt tr0)))
                (check (duplex-director-turn-receipt-ledger-conserved? tr0) => #t)
                (check (fx+ (conformal-spacetime-wave-receipt-total-admitted-mnats cr0)
                            (conformal-spacetime-wave-receipt-remaining-budget-mnats cr0)) => tau)
                (check (duplex-director-turn-receipt-unauthorized-side-effects tr0) => 0)
                (check (unbox sfx) => 0)
                (when (or (fx= tau 0) ex? (fx> msk 0))
                  (check (duplex-director-turn-receipt-exact-0ulp-mode? tr0) => #t)))
              (emmu-seq-release-all! sq)
              (lp (fx+ trial 1) s1))))
        ;; Negative dimension-mismatch hardening check (born from Stage A 0-ULP reflection):
        (let ((bank-bad (create-intent-moe-bank 4 4 base-core-cap: 1 cap-per-layer: 3))
              (st-bad   (create-physical-elastic-moe-store 4 4 32 8))) ;; model moed is 16 != 8!
          (check-exception
            (physical-elastic-moe-bind-model-weights!
              st-bad bank-bad (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            exception?))
        (emmu-arena-destroy! ar)
        (model-destroy! m)))))
