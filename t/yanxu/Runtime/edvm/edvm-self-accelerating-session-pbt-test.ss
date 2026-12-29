;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Randomized Property-Based Test Suite for Self-Accelerating
;;; Multi-Turn Epistemic Session & Bellman-Cartridge Zero-Wave Crystallization
;;; (`t/yanxu/Runtime/edvm/edvm-self-accelerating-session-pbt-test.ss`, < 400 LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/self-accelerating-session)

(export edvm-self-accelerating-session-pbt-test)

(def (%build-test-hybrid-fixture seed)
  (let* ((nl 4) (hdim 32) (moed 16) (nexp 6) (vsz 128)
         (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 seed))
         (lmh (model-prop m 'lm-head)))
    ;; Calibrated dominant Zipf hot-token head (row 3 clearly dominant across sub-depth & full-depth,
    ;; while cold tail 16..127 is attenuated so 0-ULP Vocab-Quotient & sub-depth confirmation converge)
    (let lp ((i 0))
      (when (fx< i (fx* vsz hdim))
        (let ((row (fxquotient i hdim)))
          (f32vector-set! lmh i
            (cond ((fx= row 3) (fl* 4.0 (flabs (f32vector-ref lmh i))))
                  ((fx< row 16) (fl* 0.6 (f32vector-ref lmh i)))
                  (else (fl* 0.05 (f32vector-ref lmh i))))))
        (lp (fx+ i 1))))
    (let ((emb (model-prop m 'tok-embed)))
      (let lp ((j 0))
        (when (fx< j hdim)
          (f32vector-set! emb (fx+ (fx* 6 hdim) j) 0.5)
          (f32vector-set! emb (fx+ (fx* 8 hdim) j) 0.5)
          (lp (fx+ j 1)))))
    (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16)
    m))

(def edvm-self-accelerating-session-pbt-test
  (test-suite "Runtime.Edvm — Self-Accelerating Multi-Turn Epistemic Session & Zero-Wave Crystallization"

    (test-case "POO C4 contract admissibility, EdvmScopeType seal, fail-closed 5-lane FWHT guard & 1/5 LeanPoo recert"
      (check (element? EdvmScopeType (.@ Edvm core exports)) => #t)
      (check (engine-contract-admissible? EdvmSelfAcceleratingSessionProto. 'unit) => #t)
      (check (and (memq 'multi-turn-monotonic-shannon-self-acceleration
                        (engine-capabilities EdvmSelfAcceleratingSessionProto.)) #t) => #t)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cert) (self-accelerating-session-recertify-policy! obl5 2)))
                (check ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111))
              (let-values (((bad? _p _c) (self-accelerating-session-recertify-policy! obl5 1)))
                (check bad? => #f)))))))

    (test-case "Monotonic multi-turn staircase (Explore -> Crystallize -> 0-Wave L0) + heterogeneous peer graduation + OESTM/DRed de-crystallization"
      (reset-self-accelerating-session-metrics!)
      (let* ((pcap  (make-native-leanpoo-proof-kernel-capability))
             (dcap  (make-hermetic-host-block-device-capability))
             (m     (%build-test-hybrid-fixture 20261281))
             (m-gqa (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 96 4 20261282))
             (m-mla (model-create-mla-moe 2 28 4 8 16 8 4 2 16 0 112 4 20261283))
             (nl    4) (hdim 32) (moed 16) (nexp 6)
             (exp-b (* 3 hdim moed 4))
             (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
             (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
             (ar    (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
             (sq1   (emmu-seq-create ar 8)) (sq2 (emmu-seq-create ar 8))
             (sq3   (emmu-seq-create ar 8)) (sq4 (emmu-seq-create ar 8))
             (mf    (create-edvm-seq-manifold 32 nl))
             (mf-g  (create-edvm-seq-manifold 32 2))
             (mf-m  (create-edvm-seq-manifold 32 2))
             (sgpt  (sgpt-plasticity-runtime-create hdim 4))
             (sg-g  (sgpt-plasticity-runtime-create 24 4))
             (sg-m  (sgpt-plasticity-runtime-create 28 4))
             (ob-g  (oestm-bank-create 16 8))
             (ob-m  (oestm-bank-create 16 8))
             (peng  (create-jepa-ascent-provenance-engine))
             (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng)))
        (with-formal-proof-kernel-capability pcap
          (lambda ()
            (with-host-block-device-capability dcap
              (lambda ()
                (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                                 expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b tau-tail-bps: 800))
                       (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                       (pstore (create-physical-elastic-moe-store
                                 nl nexp hdim moed backing-path: "sas-staircase.bin" eora-rank: 2 ring-cap-bytes: 4096))
                       (tx-fed (epistemic-federation-runtime-create 9101 1 128 7771))
                       (rx-gqa (epistemic-federation-runtime-create 9202 2 96 7771 sgpt-runtime: sg-g))
                       (rx-mla (epistemic-federation-runtime-create 9303 3 112 7771 sgpt-runtime: sg-m)))
                  (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
                  (physical-elastic-moe-bind-model-weights!
                    pstore bank (model-prop m 'layers)
                    layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                  (intent-moe-bind-user-intent! bank 1 'coding '(2 3))
                  (uma-coexist-sync-telemetry! ugov bank target-bytes-override: (* nl 3 exp-b))
                  (attach-edvm-manifold! sq1 mf) (attach-edvm-manifold! sq2 mf)
                  (attach-edvm-manifold! sq3 mf) (attach-edvm-manifold! sq4 mf)
                  (let* ((csg   (create-conformal-spacetime-governor
                                  tau-cert-mnats: 160 subdepth-risk-mnats: 25
                                  adaptive-k-risk-mnats: 20 q2-eora-risk-mnats: 18 q2-warm-risk-mnats: 30
                                  moe-bank: bank uma-governor: ugov slab-store: pstore))
                         (dir   (create-duplex-epistemic-director jrt csg mf))
                         (sess  (create-self-accelerating-session dir sgpt))
                         (lanes '#(#x1122 #x3344 #x5566 #x7788 #x99AA #xBBCC #xDDEE #xFF00))
                         (peers (list (list 'peer-gqa 1 1 1 rx-gqa m-gqa mf-g sg-g)
                                      (list 'peer-mla 2 2 1 rx-mla m-mla mf-m sg-m))))
                    ;; Negative guard: < 5 FWHT lanes fails closed immediately
                    (check-exception
                      (self-accelerating-session-step! sess m sq1 0 6 'bad-lanes '#(1 2 3 4))
                      true)
                    (duplex-director-register-peer-revocation-hook!
                      dir (lambda (cid)
                            (edvm-revoke-graduated-clause-dred! mf-g sg-g ob-g '(0) cid)
                            (edvm-revoke-graduated-clause-dred! mf-m sg-m ob-m '(0) cid)))
                    (let* ((r1 (self-accelerating-session-step!
                                 sess m sq1 0 6 'subgoal-alpha lanes premise-clause: 3))
                           (r2 (self-accelerating-session-step!
                                 sess m sq2 0 6 'subgoal-alpha lanes premise-clause: 3
                                 tx-federation: tx-fed peer-specs: peers))
                           (r3 (self-accelerating-session-step!
                                 sess m sq3 0 6 'subgoal-alpha lanes premise-clause: 3)))
                      (check (self-accelerating-session-monotonic-staircase? r1 r2 r3) => #t)
                      (check (self-accelerating-turn-receipt-neural-layers-woken r1) => 4)
                      (check (< (self-accelerating-turn-receipt-neural-layers-woken r2) 4) => #t)
                      (check (self-accelerating-turn-receipt-neural-layers-woken r3) => 0)
                      (check (self-accelerating-turn-receipt-physical-shannon-bytes r3) => 64)
                      (check (self-accelerating-turn-receipt-gdn-ro-mode r1) => 1)
                      (check (self-accelerating-turn-receipt-coordinates-frozen? r1) => #t)
                      (check (self-accelerating-turn-receipt-peer-graduated-mounts r2) => 2)
                      (check (> (fl/ (exact->inexact (self-accelerating-turn-receipt-physical-shannon-bytes r1))
                                     (exact->inexact (self-accelerating-turn-receipt-physical-shannon-bytes r3)))
                                100.0) => #t)
                      (let-values (((h-g _vg wg)
                                    (l0-morphism-tlb-lookup-and-run
                                      (sgpt-plasticity-runtime-morphism-tlb sg-g) 'subgoal-alpha lanes 0 0 '(0 6 0)))
                                   ((h-m _vm wm)
                                    (l0-morphism-tlb-lookup-and-run
                                      (sgpt-plasticity-runtime-morphism-tlb sg-m) 'subgoal-alpha lanes 0 0 '(0 6 0))))
                        (check (and h-g h-m (fx= wg 0) (fx= wm 0)) => #t))
                      ;; Retract premise clause 3 via OESTM -> DRed; verify instant de-crystallization & 0 stale L0 hits!
                      (let* ((ov (self-accelerating-session-retract-premise! sess 3))
                             (r4 (self-accelerating-session-step!
                                   sess m sq4 0 6 'subgoal-alpha lanes premise-clause: 3)))
                        (check (oestm-commit-verdict-committed? ov) => #t)
                        (check (self-accelerating-turn-receipt-phase r4) => 'decrystallized-dred-fallback)
                        (check (self-accelerating-turn-receipt-neural-layers-woken r4) => 4)
                        (check (self-accelerating-turn-receipt-exact-0ulp-mode? r4) => #t)
                        (check (self-accelerating-turn-receipt-stale-l0-hits r4) => 0)
                        (let-values (((hg2 _v1 _w1)
                                      (l0-morphism-tlb-lookup-and-run
                                        (sgpt-plasticity-runtime-morphism-tlb sg-g)
                                        'subgoal-alpha lanes 0
                                        (sgpt-page-table-rectification-epoch (sgpt-plasticity-runtime-page-table sg-g))
                                        '(0 6 8)))
                                     ((hm2 _v2 _w2)
                                      (l0-morphism-tlb-lookup-and-run
                                        (sgpt-plasticity-runtime-morphism-tlb sg-m)
                                        'subgoal-alpha lanes 0
                                        (sgpt-page-table-rectification-epoch (sgpt-plasticity-runtime-page-table sg-m))
                                        '(0 6 8))))
                          (check hg2 => #f)
                          (check hm2 => #f)))))
                  (epistemic-federation-runtime-close! tx-fed)
                  (epistemic-federation-runtime-close! rx-gqa)
                  (epistemic-federation-runtime-close! rx-mla)
                  (physical-elastic-moe-store-close! pstore))))))
        (for-each emmu-seq-release-all! (list sq1 sq2 sq3 sq4))
        (emmu-arena-destroy! ar)
        (model-destroy! m) (model-destroy! m-gqa) (model-destroy! m-mla)))

    (test-case "Adversarial 4-hop laundered taint blocks crystallization + RMS sphere drift fallback + grammar-mask 0-ULP exactness"
      (let* ((pcap (make-native-leanpoo-proof-kernel-capability))
             (m    (%build-test-hybrid-fixture 20261284))
             (nl   4) (hdim 32) (vsz 128)
             (ar   (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
             (sqt1 (emmu-seq-create ar 8)) (sqt2 (emmu-seq-create ar 8))
             (sqc1 (emmu-seq-create ar 8)) (sqc2 (emmu-seq-create ar 8))
             (sqc3 (emmu-seq-create ar 8)) (sq-r (emmu-seq-create ar 8)) (sq-g (emmu-seq-create ar 8))
             (mf   (create-edvm-seq-manifold 32 nl))
             (sgpt (sgpt-plasticity-runtime-create hdim 4))
             (peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime hdim 4 provenance-engine: peng)))
        (with-formal-proof-kernel-capability pcap
          (lambda ()
            (jepa-ascent-record-fact! peng 401 'untrusted-screen-or-web-payload)
            (jepa-ascent-record-fact! peng 402 'trusted-system-state)
            (jepa-ascent-record-fact! peng 403 'trusted-system-state)
            (jepa-ascent-record-fact! peng 404 'trusted-system-state)
            (jepa-ascent-record-derivation! peng 401 402)
            (jepa-ascent-record-derivation! peng 402 403)
            (jepa-ascent-record-derivation! peng 403 404)
            (jepa-ascent-bind-clause-fact! peng 7 404)
            (let* ((csg   (create-conformal-spacetime-governor tau-cert-mnats: 140))
                   (dir   (create-duplex-epistemic-director jrt csg mf))
                   (sess  (create-self-accelerating-session dir sgpt max-drift-ratio: 1.15))
                   (lanes '#(#x9901 #x9902 #x9903 #x9904 #x9905 #x9906))
                   (rt1   (self-accelerating-session-step! sess m sqt1 0 5 'tainted-goal lanes premise-clause: 7))
                   (rt2   (self-accelerating-session-step! sess m sqt2 0 5 'tainted-goal lanes premise-clause: 7)))
              (check (self-accelerating-turn-receipt-phase rt1) => 'taint-blocked-exact-fallback)
              (check (self-accelerating-turn-receipt-phase rt2) => 'taint-blocked-exact-fallback)
              (check (self-accelerating-turn-receipt-taint-blocked? rt2) => #t)
              (check (self-accelerating-turn-receipt-crystallized-l0? rt2) => #f)
              (let* ((lanes2 '#(#xAA11 #xBB22 #xCC33 #xDD44 #xEE55 #xFF66))
                     (p-norm (make-f32vector hdim 0.5))
                     (p-wild (make-f32vector hdim 3.5))
                     (u1     (self-accelerating-session-step!
                               sess m sqc1 0 8 'clean-goal lanes2 premise-clause: 2 hidden-probe-f32: p-norm))
                     (u2     (self-accelerating-session-step!
                               sess m sqc2 0 8 'clean-goal lanes2 premise-clause: 2 hidden-probe-f32: p-norm))
                     (u3     (self-accelerating-session-step!
                               sess m sqc3 0 8 'clean-goal lanes2 premise-clause: 2 hidden-probe-f32: p-norm))
                     (bs     (vocab-bitset-create vsz)))
                (check (self-accelerating-session-monotonic-staircase? u1 u2 u3) => #t)
                (vocab-bitset-allow! bs 4) (vocab-bitset-allow! bs 17) (vocab-bitset-allow! bs 29)
                (let-values (((ref-tok _rlg ref-fnv) (forward-row-step! m sq-r 0 8 bs #t 0 nl #f)))
                  (let ((ug (self-accelerating-session-step!
                              sess m sq-g 0 8 'clean-goal lanes2 premise-clause: 2
                              hidden-probe-f32: p-norm mask-or-u64: bs want-logits?: #t)))
                    (check (self-accelerating-turn-receipt-phase ug) => 'exact-0ulp-bypass)
                    (check (self-accelerating-turn-receipt-exact-0ulp-mode? ug) => #t)
                    (check (self-accelerating-turn-receipt-winner-token ug) => ref-tok)
                    (check (self-accelerating-turn-receipt-logits-fnv64 ug) => ref-fnv)))
                (let ((ud (self-accelerating-session-step!
                            sess m sqc3 0 8 'clean-goal lanes2 premise-clause: 2 hidden-probe-f32: p-wild)))
                  (check (self-accelerating-turn-receipt-phase ud) => 'rms-drift-fallback)
                  (check (self-accelerating-turn-receipt-neural-layers-woken ud) => nl)
                  (check (self-accelerating-turn-receipt-stale-l0-hits ud) => 0))))))
        (for-each emmu-seq-release-all! (list sqt1 sqt2 sqc1 sqc2 sqc3 sq-r sq-g))
        (emmu-arena-destroy! ar)
        (model-destroy! m)))

    (test-case "Randomized 24-turn multi-subgoal PBT: conformal risk conservation & zero stale L0 hits"
      (let* ((pcap (make-native-leanpoo-proof-kernel-capability))
             (m    (%build-test-hybrid-fixture 20261285))
             (nl   4) (hdim 32)
             (ar   (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (mf   (create-edvm-seq-manifold 32 nl))
             (sgpt (sgpt-plasticity-runtime-create hdim 4))
             (peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime hdim 4 provenance-engine: peng))
             (csg  (create-conformal-spacetime-governor tau-cert-mnats: 120 subdepth-risk-mnats: 20))
             (dir  (create-duplex-epistemic-director jrt csg mf))
             (sess (create-self-accelerating-session dir sgpt)))
        (with-formal-proof-kernel-capability pcap
          (lambda ()
            (let lp ((k 0) (st 13579))
              (when (fx< k 24)
                (let* ((st1 (fxand (fx+ (fx* st 1103515245) 12345) #x3fffffff))
                       (gid (fxmodulo st1 3))
                       (key (cond ((fx= gid 0) 'pbt-g0) ((fx= gid 1) 'pbt-g1) (else 'pbt-g2)))
                       (lns (vector (fx+ 100 gid) (fx+ 200 gid) (fx+ 300 gid)
                                    (fx+ 400 gid) (fx+ 500 gid) (fx+ 600 gid)))
                       (cid (fx+ gid 1))
                       (tok (if (fx= gid 0) 6 8))
                       (sq  (emmu-seq-create ar 6)))
                  (when (fx= k 14)
                    (self-accelerating-session-retract-premise! sess 1))
                  (let ((rc (self-accelerating-session-step!
                              sess m sq 0 tok key lns premise-clause: cid
                              exact-lossless?: (fx= (fxmodulo st1 7) 0))))
                    (check (self-accelerating-turn-receipt-ledger-conserved? rc) => #t)
                    (check (self-accelerating-turn-receipt-stale-l0-hits rc) => 0)
                    (when (and (fx>= k 14) (fx= cid 1) (fx= k 14))
                      (check (not (eq? (self-accelerating-turn-receipt-phase rc) 'zero-wave-l0-hit)) => #t)))
                  (emmu-seq-release-all! sq)
                  (lp (fx+ k 1) st1))))))
        (emmu-arena-destroy! ar)
        (model-destroy! m)))))
