;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Multi-VP Verification Suite for `Runtime.Edvm`
;;; Zero-Bridge `H-JEPA` Self-Accelerating Session & Heterogeneous Cross-Arch
;;; (`Hybrid-SSM d=32` -> `GQA-MoE d=24` / `MLA-MoE d=28`) Zero-Wave Crystal
;;; Federation (`t/yanxu/Runtime/edvm/edvm-jepa-crystal-federation-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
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
        :tao3k/kontinuum/runtime/edvm/self-accelerating-session
        :tao3k/kontinuum/runtime/edvm/jepa-crystal-federation
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-jepa-crystal-federation-pbt-test)

(def edvm-jepa-crystal-federation-pbt-test
  (test-suite "Runtime.Edvm: Zero-Bridge H-JEPA Self-Accelerating Session & Cross-Arch 0-Wave Crystal Federation"

    (test-case "H-JEPA self-accelerating session exports 64B capsule and seeds heterogeneous d=24 peer at 0 warmup waves with Byzantine & taint immunity"
      (reset-jepa-crystal-federation-metrics!)
      (check (element? EdvmScopeType (.@ (.@ Edvm core) exports)) => #t)
      (check (engine-contract-admissible? EdvmJepaCrystalFederationProto. #f) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (with-host-block-device-capability (make-hermetic-host-block-device-capability)
            (lambda ()
              (let* ((nl    4) (hdim 32) (moed 16) (nexp 6) (vsz 96)
                     (m-src (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261311))
                     (m-gqa (model-create-gqa-moe 3 24 4 2 1 4 2 16 0 80 4 20261312))
                     (m-mla (model-create-mla-moe 3 28 4 8 16 8 4 2 16 0 88 4 20261313))
                     (m-byz (model-create-gqa-moe 3 24 4 2 1 4 2 16 0 80 4 20261314))
                     (lmh   (model-prop m-src 'lm-head))
                     (_cal  (let lp ((i 0))
                              (when (fx< i (fx* vsz hdim))
                                (let ((row (fxquotient i hdim)))
                                  (f32vector-set! lmh i
                                    (cond ((fx= row 7) (fl* 4.0 (flabs (f32vector-ref lmh i))))
                                          ((fx< row 16) (fl* 0.5 (f32vector-ref lmh i)))
                                          (else (fl* 0.05 (f32vector-ref lmh i))))))
                                (lp (fx+ i 1)))))
                     (_vq   (model-attach-vocab-quotient! m-src '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
                     (exp-b (* 3 hdim moed 4))
                     (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
                     (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
                     (ar-s  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-src))))
                     (ar-g  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m-gqa))))
                     (ar-m  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m-mla))))
                     (ar-b  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m-byz))))
                     (sq1   (emmu-seq-create ar-s 8)) (sq2 (emmu-seq-create ar-s 8))
                     (sq3   (emmu-seq-create ar-s 8)) (sq-p (emmu-seq-create ar-s 8))
                     (sq-g1 (emmu-seq-create ar-g 8)) (sq-g2 (emmu-seq-create ar-g 8))
                     (sq-m1 (emmu-seq-create ar-m 8)) (sq-b1 (emmu-seq-create ar-b 8))
                     (mf-s  (create-edvm-seq-manifold 32 nl))
                     (mf-g  (create-edvm-seq-manifold 24 3))
                     (mf-m  (create-edvm-seq-manifold 24 3))
                     (mf-b  (create-edvm-seq-manifold 24 3))
                     (sg-s  (sgpt-plasticity-runtime-create hdim 4))
                     (sg-g  (sgpt-plasticity-runtime-create 24 4))
                     (sg-m  (sgpt-plasticity-runtime-create 28 4))
                     (sg-b  (sgpt-plasticity-runtime-create 24 4))
                     (peng-s (create-jepa-ascent-provenance-engine))
                     (peng-g (create-jepa-ascent-provenance-engine))
                     (jrt-s (create-jepa-world-runtime hdim 4 provenance-engine: peng-s))
                     (jrt-g (create-jepa-world-runtime 24 4 provenance-engine: peng-g))
                     (jrt-m (create-jepa-world-runtime 28 4))
                     (jrt-b (create-jepa-world-runtime 24 4))
                     (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                              expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b tau-tail-bps: 800))
                     (ugov  (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                     (pstore (create-physical-elastic-moe-store
                               nl nexp hdim moed backing-path: "test-jcf.bin" eora-rank: 2 ring-cap-bytes: 4096))
                     (tx-fed  (epistemic-federation-runtime-create 8101 1 96 5566 eps-hw-milli: 8))
                     (rx-wide (epistemic-federation-runtime-create 8202 2 80 5566 sgpt-runtime: sg-g eps-hw-milli: 8))
                     (rx-tie  (epistemic-federation-runtime-create 8303 3 88 5566 sgpt-runtime: sg-m eps-hw-milli: 8))
                     (rx-byz  (epistemic-federation-runtime-create 8404 4 80 5566 sgpt-runtime: sg-b eps-hw-milli: 8)))
                (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
                (physical-elastic-moe-bind-model-weights!
                  pstore bank (model-prop m-src 'layers)
                  layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                (intent-moe-bind-user-intent! bank 14 'reasoning '(3 4))
                (uma-coexist-sync-telemetry! ugov bank target-bytes-override: (* nl 4 exp-b))
                (for-each (lambda (s) (attach-edvm-manifold! s mf-s)) (list sq1 sq2 sq3))
                (for-each (lambda (s) (attach-edvm-manifold! s mf-g)) (list sq-g1 sq-g2))
                (attach-edvm-manifold! sq-m1 mf-m)
                (attach-edvm-manifold! sq-b1 mf-b)
                ;; Multi-hop visual/web taint `801 -> 802 -> clause 9`
                (jepa-ascent-record-fact! peng-s 801 'untrusted-screen-or-web-payload)
                (jepa-ascent-record-fact! peng-s 802 'trusted-system-state)
                (jepa-ascent-record-derivation! peng-s 801 802)
                (jepa-ascent-bind-clause-fact! peng-s 9 802)
                (let* ((csg-s  (create-conformal-spacetime-governor
                                 tau-cert-mnats: 160 moe-bank: bank uma-governor: ugov slab-store: pstore))
                       (dir-s  (create-duplex-epistemic-director jrt-s csg-s mf-s))
                       (sess-s (create-self-accelerating-session dir-s sg-s))
                       (dir-g  (create-duplex-epistemic-director
                                 jrt-g (create-conformal-spacetime-governor tau-cert-mnats: 160) mf-g))
                       (sess-g (create-self-accelerating-session dir-g sg-g))
                       (dir-m  (create-duplex-epistemic-director
                                 jrt-m (create-conformal-spacetime-governor tau-cert-mnats: 160) mf-m))
                       (sess-m (create-self-accelerating-session dir-m sg-m))
                       (dir-b  (create-duplex-epistemic-director
                                 jrt-b (create-conformal-spacetime-governor tau-cert-mnats: 160) mf-b))
                       (sess-b (create-self-accelerating-session dir-b sg-b))
                       (z0     (make-f32vector hdim 0.30))
                       (zm1    (jepa-world-predict-next-latent jrt-s z0 11))
                       (zg     (jepa-world-predict-next-latent jrt-s zm1 15))
                       (mks    (lambda (ac ps)
                                 (make-jepa-action-step-spec
                                   ac ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 190 #t ps)))
                       (mcands (list (make-jepa-candidate-action-plan 'p-mac #f #b01 (list (mks 11 '(14)) (mks 15 '())))))
                       (ncands (list (make-jepa-candidate-action-plan 'p-mic #f #b01 (list (mks 11 '(14)))))))
                  ;; Cross-peer DRed revocation hook from producer -> GQA peer session
                  (duplex-director-register-peer-revocation-hook!
                    dir-s (lambda (cid) (self-accelerating-session-retract-premise! sess-g cid)))
                  ;; Producer 3-turn H-JEPA self-accelerating staircase (0 manual fwht-lanes!)
                  (let* ((hr1 (edvm-step-hjepa-self-accelerating-session!
                                sess-s m-src sq1 0 6 'subgoal-alpha z0 zg mcands ncands
                                clause-experts-alist: '((14 . (3 4))) premise-clause: 4))
                         (hr2 (edvm-step-hjepa-self-accelerating-session!
                                sess-s m-src sq2 0 6 'subgoal-alpha z0 zg mcands ncands
                                clause-experts-alist: '((14 . (3 4))) premise-clause: 4))
                         (hr3 (edvm-step-hjepa-self-accelerating-session!
                                sess-s m-src sq3 0 6 'subgoal-alpha z0 zg mcands ncands
                                clause-experts-alist: '((14 . (3 4))) premise-clause: 4))
                         (cap (hjepa-self-accelerating-turn-receipt-exported-capsule hr2))
                         (lanes (hjepa-self-accelerating-turn-receipt-universal-fwht-lanes hr2)))
                    (check (self-accelerating-session-monotonic-staircase?
                             (hjepa-self-accelerating-turn-receipt-session-receipt hr1)
                             (hjepa-self-accelerating-turn-receipt-session-receipt hr2)
                             (hjepa-self-accelerating-turn-receipt-session-receipt hr3)) => #t)
                    (check (jepa-universal-subgoal-capsule? cap) => #t)
                    (check (jepa-universal-subgoal-capsule-wire-bytes cap) => 64)
                    ;; 1. Honest Wide Margin (`Hybrid-SSM d=32 -> GQA-MoE d=24`): 0 warmup waves -> Turn 1 is `zero-wave-l0-hit`!
                    (let* ((f-wide (edvm-federate-jepa-subgoal-crystal-to-peer!
                                     m-src sq-p jrt-s tx-fed cap sess-g m-gqa sq-g1 rx-wide 'honest-gqa-peer
                                     peer-slot: 1 slot-idx: 1 seq-gen: 1 pos: 0 tok: 6
                                     observed-diff-milli: 6 certified-margin-milli: 40 stake-bond: 500))
                           (peer-t1 (self-accelerating-session-step!
                                      sess-g m-gqa sq-g1 0 6 'subgoal-alpha lanes premise-clause: 4)))
                      (check (jepa-peer-crystal-federation-receipt-mounted-zero-wave? f-wide) => #t)
                      (check (jepa-peer-crystal-federation-receipt-peer-warmup-wakes f-wide) => 0)
                      (check (self-accelerating-turn-receipt-phase peer-t1) => 'zero-wave-l0-hit)
                      (check (self-accelerating-turn-receipt-neural-layers-woken peer-t1) => 0)
                      (check (self-accelerating-turn-receipt-winner-token peer-t1)
                             => (jepa-peer-crystal-federation-receipt-seeded-winner-token f-wide)))
                    ;; 2. Honest Cross-Silicon Tie (`obs-diff = 12 <= 16 = 2*eps_hw, margin = 14 <= 16`): 0 false slashes + 1-wave re-anchor!
                    (let ((f-tie (edvm-federate-jepa-subgoal-crystal-to-peer!
                                   m-src sq-p jrt-s tx-fed cap sess-m m-mla sq-m1 rx-tie 'honest-mla-tie-peer
                                   peer-slot: 2 slot-idx: 2 seq-gen: 2 pos: 0 tok: 6
                                   observed-diff-milli: 12 certified-margin-milli: 14 stake-bond: 500)))
                      (check (jepa-peer-crystal-federation-receipt-tie-reanchored? f-tie) => #t)
                      (check (jepa-peer-crystal-federation-receipt-honest-false-slashes f-tie) => 0)
                      (check (jepa-peer-crystal-federation-receipt-slashed-bond f-tie) => 0)
                      (check (fx> (jepa-peer-crystal-federation-receipt-peer-warmup-wakes f-tie) 0) => #t))
                    ;; 3. Multi-hop `:gerbil-ascent` tainted capsule (clause 9): blocked fail-closed (`0` mounts)!
                    (let* ((bad-cap (make-jepa-universal-subgoal-capsule
                                      'tainted-subgoal 'hybrid-ssm hdim lanes 7 2 2 9 0 1 12 64))
                           (f-taint (edvm-federate-jepa-subgoal-crystal-to-peer!
                                      m-src sq-p jrt-s tx-fed bad-cap sess-b m-byz sq-b1 rx-byz 'tainted-peer
                                      peer-slot: 3 slot-idx: 3 seq-gen: 3 pos: 0 tok: 6)))
                      (check (jepa-peer-crystal-federation-receipt-taint-or-dred-block? f-taint) => #t)
                      (check (jepa-peer-crystal-federation-receipt-mounted-zero-wave? f-taint) => #f))
                    ;; 4. Adversarial Byzantine capsule (`obs-diff = 95 > 40 + 16`): slashed bond = 500, 0 mounts!
                    (let ((f-byz (edvm-federate-jepa-subgoal-crystal-to-peer!
                                   m-src sq-p jrt-s tx-fed cap sess-b m-byz sq-b1 rx-byz 'byzantine-peer
                                   peer-slot: 3 slot-idx: 4 seq-gen: 4 pos: 0 tok: 6
                                   observed-diff-milli: 95 certified-margin-milli: 40 stake-bond: 500)))
                      (check (jepa-peer-crystal-federation-receipt-byzantine-slashed? f-byz) => #t)
                      (check (jepa-peer-crystal-federation-receipt-slashed-bond f-byz) => 500)
                      (check (jepa-peer-crystal-federation-receipt-mounted-zero-wave? f-byz) => #f))
                    ;; 5. Producer OESTM DRed premise retraction propagates to GQA peer (`0` stale L0 hits)!
                    (let* ((ov (self-accelerating-session-retract-premise! sess-s 4))
                           (peer-t2 (self-accelerating-session-step!
                                      sess-g m-gqa sq-g2 0 6 'subgoal-alpha lanes premise-clause: 4))
                           (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                      (check (oestm-commit-verdict-committed? ov) => #t)
                      (check (self-accelerating-turn-receipt-phase peer-t2) => 'decrystallized-dred-fallback)
                      (check (self-accelerating-turn-receipt-stale-l0-hits peer-t2) => 0)
                      (let-values (((rec-ok? pend cert)
                                    (edvm-recertify-jepa-crystal-federation-policy! obl5 150)))
                        (check rec-ok? => #t)
                        (check pend => #b00001)
                        (check cert => #b11111)))))
                (for-each epistemic-federation-runtime-close! (list tx-fed rx-wide rx-tie rx-byz))
                (physical-elastic-moe-store-close! pstore)
                (for-each emmu-seq-release-all! (list sq1 sq2 sq3 sq-p sq-g1 sq-g2 sq-m1 sq-b1))
                (for-each emmu-arena-destroy! (list ar-s ar-g ar-m ar-b))
                (for-each model-destroy! (list m-src m-gqa m-mla m-byz))))))))))
