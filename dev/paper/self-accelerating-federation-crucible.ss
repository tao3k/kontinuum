;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Self-Accelerating Multi-Turn Epistemic Session (`SAS-1..2`) & Concurrent
;;; Multi-Core ABA-Fenced `EoRA` Refinement + Dual-Track Federation (`FRM-1..2`)
;;; Empirical Paper Crucible (`dev/paper/self-accelerating-federation-crucible.ss`, < 400 LOC).

(import :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/speculative-draft-quotient
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/actor-epistemic-mesh
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/self-accelerating-session
        :tao3k/kontinuum/runtime/edvm/federated-async-refinement-mesh
        :tao3k/kontinuum/runtime/edvm/jepa-crystal-federation
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/objects)

(export run-live-self-accelerating-and-federated-refinement-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-self-accelerating-and-federated-refinement-crucible)
  (let* ((dcap  (make-hermetic-host-block-device-capability))
         (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (sas-ok? #f) (sas-gain 1.0)
         (frm-ok? #f) (mse-drop-pct 0.0)
         (jspec-ok? #f) (jspec-gain 1.0)
         (jcryst-ok? #f))
    ;; 1. Live Self-Accelerating Multi-Turn Epistemic Session (`Explore -> Crystallize -> 0-Wave L0`)
    (let* ((nl 4) (hdim 32) (moed 16) (nexp 6) (vsz 128)
           (m     (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261281))
           (m-gqa (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 96 4 20261282))
           (m-mla (model-create-mla-moe 2 28 4 8 16 8 4 2 16 0 112 4 20261283))
           (lmh   (model-prop m 'lm-head))
           (_cal  (let lp ((i 0))
                    (when (fx< i (fx* vsz hdim))
                      (let ((row (fxquotient i hdim)))
                        (f32vector-set! lmh i
                          (cond ((fx= row 3) (fl* 4.0 (flabs (f32vector-ref lmh i))))
                                ((fx< row 16) (fl* 0.6 (f32vector-ref lmh i)))
                                (else (fl* 0.05 (f32vector-ref lmh i))))))
                      (lp (fx+ i 1)))))
           (_vq   (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
           (exp-b (* 3 hdim moed 4))
           (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
           (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
           (ar    (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
           (sq1   (emmu-seq-create ar 8)) (sq2 (emmu-seq-create ar 8))
           (sq3   (emmu-seq-create ar 8)) (sq4 (emmu-seq-create ar 8))
           (sq-r  (emmu-seq-create ar 8)) (sq-g (emmu-seq-create ar 8))
           (mf    (create-edvm-seq-manifold 32 nl))
           (mf-g  (create-edvm-seq-manifold 24 2)) (mf-m (create-edvm-seq-manifold 24 2))
           (sgpt  (sgpt-plasticity-runtime-create hdim 4))
           (sg-g  (sgpt-plasticity-runtime-create 24 4)) (sg-m (sgpt-plasticity-runtime-create 28 4))
           (ob-g  (oestm-bank-create 16 8)) (ob-m (oestm-bank-create 16 8))
           (peng  (create-jepa-ascent-provenance-engine))
           (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng)))
      (with-host-block-device-capability dcap
        (lambda ()
          (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                           expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b tau-tail-bps: 800))
                 (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                 (pstore (create-physical-elastic-moe-store
                           nl nexp hdim moed backing-path: "paper-sas.bin" eora-rank: 2 ring-cap-bytes: 4096))
                 (tx-fed (epistemic-federation-runtime-create 9101 1 128 7771))
                 (rx-gqa (epistemic-federation-runtime-create 9202 2 96 7771 sgpt-runtime: sg-g))
                 (rx-mla (epistemic-federation-runtime-create 9303 3 112 7771 sgpt-runtime: sg-m)))
            (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
            (physical-elastic-moe-bind-model-weights!
              pstore bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (for-each (lambda (s) (attach-edvm-manifold! s mf)) (list sq1 sq2 sq3 sq4))
            (let ((rtr (create-endogenous-substrate-router bank seq-manifold: mf slab-store: pstore)))
              (router-route-utterance-turn! rtr m sq1 0 intent-id: 1 utterance-tokens: '(6)
                proposed-act: 'binding-state-update endorsed?: #t))
            (uma-coexist-sync-telemetry! ugov bank target-bytes-override: (* nl 3 exp-b))
            (jepa-ascent-record-fact! peng 501 'untrusted-screen-or-web-payload)
            (jepa-ascent-record-fact! peng 502 'trusted-system-state)
            (jepa-ascent-record-derivation! peng 501 502)
            (jepa-ascent-bind-clause-fact! peng 7 502)
            (let* ((csg   (create-conformal-spacetime-governor
                            tau-cert-mnats: 160 moe-bank: bank uma-governor: ugov slab-store: pstore))
                   (dir   (create-duplex-epistemic-director jrt csg mf))
                   (sess  (create-self-accelerating-session dir sgpt))
                   (lanes '#(#x1122 #x3344 #x5566 #x7788 #x99AA #xBBCC))
                   (peers (list (list 'peer-gqa 1 1 1 rx-gqa m-gqa mf-g sg-g)
                                (list 'peer-mla 2 2 1 rx-mla m-mla mf-m sg-m))))
              (duplex-director-register-peer-revocation-hook!
                dir (lambda (cid)
                      (edvm-revoke-graduated-clause-dred! mf-g sg-g ob-g '(0) cid)
                      (edvm-revoke-graduated-clause-dred! mf-m sg-m ob-m '(0) cid)))
              (let* ((rt (self-accelerating-session-step! sess m sq1 0 5 'taint-g lanes premise-clause: 7))
                     (r1 (self-accelerating-session-step! sess m sq1 1 6 'clean-g lanes premise-clause: 3))
                     (r2 (self-accelerating-session-step! sess m sq2 1 6 'clean-g lanes premise-clause: 3
                           tx-federation: tx-fed peer-specs: peers))
                     (r3 (self-accelerating-session-step! sess m sq3 1 6 'clean-g lanes premise-clause: 3))
                     (bs (vocab-bitset-create vsz)))
                (vocab-bitset-allow! bs 4) (vocab-bitset-allow! bs 19)
                (let-values (((ref-t _rl ref-fnv) (forward-row-step! m sq-r 0 6 bs #t 0 nl #f))
                             ((rec-ok? _p _c) (self-accelerating-session-recertify-policy! obl5 2)))
                  (let* ((rg (self-accelerating-session-step!
                               sess m sq-g 0 6 'clean-g lanes premise-clause: 3 mask-or-u64: bs want-logits?: #t))
                         (ov (self-accelerating-session-retract-premise! sess 3))
                         (r4 (self-accelerating-session-step! sess m sq4 1 6 'clean-g lanes premise-clause: 3)))
                    (set! sas-gain
                      (fl/ (exact->inexact (self-accelerating-turn-receipt-physical-shannon-bytes r1))
                           (exact->inexact (self-accelerating-turn-receipt-physical-shannon-bytes r3))))
                    (set! sas-ok?
                      (and rec-ok?
                           (eq? (self-accelerating-turn-receipt-phase rt) 'taint-blocked-exact-fallback)
                           (self-accelerating-session-monotonic-staircase? r1 r2 r3)
                           (fx= (self-accelerating-turn-receipt-peer-graduated-mounts r2) 2)
                           (fx= (self-accelerating-turn-receipt-winner-token rg) ref-t)
                           (= (self-accelerating-turn-receipt-logits-fnv64 rg) ref-fnv)
                           (oestm-commit-verdict-committed? ov)
                           (eq? (self-accelerating-turn-receipt-phase r4) 'decrystallized-dred-fallback)
                           (fx= (self-accelerating-turn-receipt-stale-l0-hits r4) 0)
                           (fl> sas-gain 100.0)))))))
            (for-each epistemic-federation-runtime-close! (list tx-fed rx-gqa rx-mla))
            (physical-elastic-moe-store-close! pstore))))
      (for-each emmu-seq-release-all! (list sq1 sq2 sq3 sq4 sq-r sq-g))
      (emmu-arena-destroy! ar)
      (for-each model-destroy! (list m m-gqa m-mla)))
    ;; 2. Live Concurrent Multi-Core Async `EoRA` Refinement & Dual-Track Federation Mesh
    (let* ((nl 4) (hdim 64) (moed 128) (nexp 6)
           (m     (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 3 moed 0 96 4 20261291))
           (m-gqa (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 64 4 20261293))
           (m-mla (model-create-mla-moe 2 28 4 8 16 8 4 2 16 0 80 4 20261294))
           (m-byz (model-create-gqa-moe 2 24 4 2 1 4 2 16 0 64 4 20261295))
           (bpb   (max 1024 (model-kv-block-bytes m)))
           (ar-s  (emmu-arena-create 24 bpb)) (ar-d (emmu-arena-create 24 bpb))
           (sq-s  (emmu-seq-create ar-s 8))   (sq-d (emmu-seq-create ar-d 8)) (sq-p (emmu-seq-create ar-s 8))
           (cpool (emuu-canonical-pool-create))
           (mf-g  (create-edvm-seq-manifold 24 2)) (mf-m (create-edvm-seq-manifold 24 2)) (mf-b (create-edvm-seq-manifold 24 2))
           (sg-g  (sgpt-plasticity-runtime-create 24 4)) (sg-m (sgpt-plasticity-runtime-create 28 4)) (sg-b (sgpt-plasticity-runtime-create 24 4)))
      (let lp ((p 0)) (when (fx< p 8) (forward-row-step! m sq-s p (fx+ 3 p) 0 #f 0 nl #f) (lp (fx+ p 1))))
      (let ((buf (make-u8vector bpb 0)))
        (let blp ((bi 0))
          (when (fx< bi (emmu-seq-block-count sq-s))
            (emmu-slab-read-bytes! ar-s (emmu-seq-block-at sq-s bi) buf 0 bpb)
            (emuu-canonical-pool-intern! cpool 1 1 (fx* bi 4) buf)
            (blp (fx+ bi 1)))))
      (let lp ((p 8)) (when (fx< p 12) (forward-row-step! m sq-s p (fx+ 11 p) 0 #f 0 nl #f) (lp (fx+ p 1))))
      (with-host-block-device-capability dcap
        (lambda ()
          (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5))
                 (pstore (create-physical-elastic-moe-store
                           nl nexp hdim moed backing-path: "paper-frm.bin"
                           eora-rank: 2 power-iters: 4 async-eora-demote?: #t))
                 (tx-fed  (epistemic-federation-runtime-create 7101 11 96 4455 eps-hw-milli: 15))
                 (rx-wide (epistemic-federation-runtime-create 7202 22 64 4455 sgpt-runtime: sg-g eps-hw-milli: 15))
                 (rx-tie  (epistemic-federation-runtime-create 7303 33 80 4455 sgpt-runtime: sg-m eps-hw-milli: 15))
                 (rx-byz  (epistemic-federation-runtime-create 7404 44 64 4455 sgpt-runtime: sg-b eps-hw-milli: 15)))
            (physical-elastic-moe-bind-model-weights!
              pstore bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (let ((rtr2 (create-endogenous-substrate-router bank slab-store: pstore)))
              (router-route-utterance-turn! rtr2 m sq-s 0 intent-id: 1
                semantic-hidden: (make-f32vector hdim 0.30)
                proposed-act: 'binding-state-update endorsed?: #t))
            (let ((demoted-total 0) (ab0 -1) (ab1 -1))
              (let llp ((l 0))
                (when (fx< l nl)
                  (for-each
                    (lambda (e)
                      (when (fx>= e 2)
                        (when (and (fx= l 0) (fx< ab0 0)) (set! ab0 e))
                        (when (and (fx= l 1) (fx< ab1 0)) (set! ab1 e))
                        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))
                        (set! demoted-total (fx+ demoted-total 1))))
                    (intent-moe-layer-hot-experts bank l))
                  (llp (fx+ l 1))))
            (let* ((tasks (map (lambda (i)
                                 (make-actor-epistemic-task-spec
                                   i (list (make-u8vector 64 (fx+ 10 (fxmodulo i 2))))
                                   (list 3 (fx+ 5 (fxmodulo i 3)))
                                   semantic-promise-digest: (fx+ 900 (fxmodulo i 2))))
                               '(0 1 2 3)))
                   (er (edvm-run-concurrent-async-eora-refinement!
                         pstore worker-lanes: 3
                         midflight-interleave-fn:
                         (lambda ()
                           (when (fx>= ab0 2) (physical-elastic-moe-transition-slot! pstore 0 ab0 'q2-eora 'cold-unloaded))
                           (when (fx>= ab1 2) (physical-elastic-moe-transition-slot! pstore 1 ab1 'q2-eora 'q2-warm))
                           (edvm-run-actor-epistemic-mesh! m tasks worker-lanes: 2))))
                   (fr (edvm-run-federated-split-merkle-and-byzantine-handoff!
                         ar-s sq-s ar-d sq-d cpool m sq-p tx-fed
                         m-gqa mf-g sg-g rx-wide m-mla mf-m sg-m rx-tie m-byz mf-b sg-b rx-byz
                         'paper-fed-lemma '#(#x1234 #x2345 #x3456 #x4567 #x5678 #x6789) 2 0 5)))
              (let-values (((rec-ok? _p _c) (edvm-recertify-federated-refinement-policy! obl5 3 500)))
                (let ((w0 (concurrent-eora-refinement-receipt-warm-frobenius-sq-err er))
                      (e1 (concurrent-eora-refinement-receipt-eora-frobenius-sq-err er))
                      (n-aba (+ (if (fx>= ab0 2) 1 0) (if (fx>= ab1 2) 1 0))))
                  (set! mse-drop-pct (if (fl> w0 0.0) (fl* 100.0 (fl/ (fl- w0 e1) w0)) 0.0))
                  (set! frm-ok?
                    (and rec-ok?
                         (fx> demoted-total n-aba)
                         (fx= (concurrent-eora-refinement-receipt-commits-installed er) (fx- demoted-total n-aba))
                         (fx= (concurrent-eora-refinement-receipt-aba-stale-rejected er) n-aba)
                         (fx= (concurrent-eora-refinement-receipt-aba-stale-overwrites er) 0)
                         (concurrent-eora-refinement-receipt-distortion-strictly-reduced? er)
                         (federated-handoff-mesh-receipt-split-merkle-bit-identical? fr)
                         (federated-handoff-mesh-receipt-cross-arch-e-iso-rejected? fr)
                         (federated-handoff-mesh-receipt-honest-wide-mounted-zero-gpu? fr)
                         (federated-handoff-mesh-receipt-honest-tie-quarantined? fr)
                         (fx= (federated-handoff-mesh-receipt-honest-false-slashes fr) 0)
                         (federated-handoff-mesh-receipt-byzantine-slashed? fr)
                         (fx= (federated-handoff-mesh-receipt-byzantine-mounts fr) 0)
                         (fl> mse-drop-pct 5.0)))))))
            (for-each epistemic-federation-runtime-close! (list tx-fed rx-wide rx-tie rx-byz))
            (physical-elastic-moe-store-close! pstore))))
      (for-each emmu-seq-release-all! (list sq-s sq-d sq-p))
      (emmu-arena-destroy! ar-s) (emmu-arena-destroy! ar-d)
      (for-each model-destroy! (list m m-gqa m-mla m-byz)))
    ;; 3. Live JEPA Speculative Draft Quotient Cascade & Heterogeneous `0`-Warmup-Wave Crystal Federation
    (let* ((nl 4) (hdim 32) (vsz 96)
           (m-s   (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" 6 2 16 0 vsz 4 20261331))
           (m-g   (model-create-gqa-moe 3 24 4 2 1 4 2 16 0 80 4 20261332))
           (lmh   (model-prop m-s 'lm-head))
           (_cal  (let lp ((i 0))
                    (when (fx< i (fx* vsz hdim))
                      (let ((row (fxquotient i hdim)))
                        (f32vector-set! lmh i
                          (cond ((fx= row 5) (fl* 4.0 (flabs (f32vector-ref lmh i))))
                                ((fx< row 16) (fl* 0.5 (f32vector-ref lmh i)))
                                (else (fl* 0.05 (f32vector-ref lmh i))))))
                      (lp (fx+ i 1)))))
           (_vq   (model-attach-vocab-quotient! m-s '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
           (ar-s  (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-s))))
           (ar-g  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m-g))))
           (sq1   (emmu-seq-create ar-s 8)) (sq2 (emmu-seq-create ar-s 8)) (sqp (emmu-seq-create ar-s 8))
           (sqg1  (emmu-seq-create ar-g 8)) (sqg2 (emmu-seq-create ar-g 8))
           (mf-s  (create-edvm-seq-manifold 24 nl)) (mf-g (create-edvm-seq-manifold 24 3))
           (sg-s  (sgpt-plasticity-runtime-create hdim 4)) (sg-g (sgpt-plasticity-runtime-create 24 4))
           (peng  (create-jepa-ascent-provenance-engine))
           (jrt-s (create-jepa-world-runtime hdim 4 provenance-engine: peng))
           (jrt-g (create-jepa-world-runtime 24 4))
           (za0   (jepa-world-project-latent jrt-s (make-f32vector hdim 0.35)))
           (zb0   (jepa-world-project-latent jrt-s (let ((v (make-f32vector hdim -0.25))) (f32vector-set! v 0 0.8) v)))
           (za1   (jepa-world-predict-next-latent jrt-s za0 7))
           (zb1   (jepa-world-predict-next-latent jrt-s zb0 11))
           (zoff  (let ((v (make-f32vector hdim 0.0)))
                    (let lp ((i 0)) (when (fx< i hdim) (f32vector-set! v i (fl- 0.0 (f32vector-ref za1 i))) (lp (fx+ i 1)))) v))
           (mkb   (lambda (id tk anc d1 cm)
                    (make-jepa-draft-branch-spec
                      id tk anc #f cm 0
                      (list (make-jepa-draft-step-probe (fx+ tk 1) (if (fx= cm #b01) 7 11) d1 180 8 #f 0)
                            (make-jepa-draft-step-probe (fx+ tk 2) 19 zoff 180 8 #f 0)
                            (make-jepa-draft-step-probe (fx+ tk 3) 23 zoff 180 8 #f 0)))))
           (qrcpt (jepa-coalesce-speculative-draft-branches!
                    jrt-s (list (mkb 'sb0 10 za0 za1 #b01) (mkb 'sb1 11 za0 za1 #b01)
                                (mkb 'sb2 12 za0 za1 #b01) (mkb 'sb3 13 za0 za1 #b01)
                                (mkb 'sb4 20 zb0 zb1 #b10) (mkb 'sb5 21 zb0 zb1 #b10))
                    (lambda (b v) (cons (jepa-draft-branch-spec-branch-id b)
                                        (jepa-draft-trajectory-verdict-surviving-draft-len v))))))
      (set! jspec-gain (jepa-speculative-cascade-receipt-shannon-verify-row-gain qrcpt))
      (set! jspec-ok? (and (fx= (jepa-speculative-cascade-receipt-quotient-leader-waves qrcpt) 2)
                           (fx= (jepa-speculative-cascade-receipt-jepa-verify-rows qrcpt) 4)
                           (fl>= jspec-gain 6.0)))
      (with-host-block-device-capability dcap
        (lambda ()
          (let* ((tx-f  (epistemic-federation-runtime-create 6101 1 vsz 3344 eps-hw-milli: 8))
                 (rx-f  (epistemic-federation-runtime-create 6202 2 80 3344 sgpt-runtime: sg-g eps-hw-milli: 8))
                 (dir-s (create-duplex-epistemic-director
                          jrt-s (create-conformal-spacetime-governor tau-cert-mnats: 160) mf-s))
                 (dir-g (create-duplex-epistemic-director
                          jrt-g (create-conformal-spacetime-governor tau-cert-mnats: 160) mf-g))
                 (ss-s  (create-self-accelerating-session dir-s sg-s))
                 (ss-g  (create-self-accelerating-session dir-g sg-g))
                 (mks   (lambda (ac) (make-jepa-action-step-spec ac ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 190 #t '())))
                 (mc    (list (make-jepa-candidate-action-plan 'pm #f #b01 (list (mks 7) (mks 11)))))
                 (nc    (list (make-jepa-candidate-action-plan 'pn #f #b01 (list (mks 7)))))
                 (zg    (jepa-world-predict-next-latent jrt-s za1 11)))
            (for-each (lambda (s) (attach-edvm-manifold! s mf-s)) (list sq1 sq2))
            (for-each (lambda (s) (attach-edvm-manifold! s mf-g)) (list sqg1 sqg2))
            (duplex-director-register-peer-revocation-hook!
              dir-s (lambda (cid) (self-accelerating-session-retract-premise! ss-g cid)))
            (let* ((_h1  (edvm-step-hjepa-self-accelerating-session! ss-s m-s sq1 0 4 'paper-cryst za0 zg mc nc premise-clause: 5))
                   (h2   (edvm-step-hjepa-self-accelerating-session! ss-s m-s sq2 0 4 'paper-cryst za0 zg mc nc premise-clause: 5))
                   (cap  (hjepa-self-accelerating-turn-receipt-exported-capsule h2))
                   (lns  (hjepa-self-accelerating-turn-receipt-universal-fwht-lanes h2))
                   (fw   (edvm-federate-jepa-subgoal-crystal-to-peer!
                           m-s sqp jrt-s tx-f cap ss-g m-g sqg1 rx-f 'paper-gqa-peer
                           pos: 0 tok: 4 observed-diff-milli: 6 certified-margin-milli: 40))
                   (pt1  (self-accelerating-session-step! ss-g m-g sqg1 0 4 'paper-cryst lns premise-clause: 5))
                   (_rv  (self-accelerating-session-retract-premise! ss-s 5))
                   (pt2  (self-accelerating-session-step! ss-g m-g sqg2 0 4 'paper-cryst lns premise-clause: 5)))
              (let-values (((rec-ok? _p _c) (edvm-recertify-jepa-crystal-federation-policy! obl5 140)))
                (set! jcryst-ok?
                  (and rec-ok?
                       (jepa-peer-crystal-federation-receipt-mounted-zero-wave? fw)
                       (eq? (self-accelerating-turn-receipt-phase pt1) 'zero-wave-l0-hit)
                       (fx= (self-accelerating-turn-receipt-neural-layers-woken pt1) 0)
                       (eq? (self-accelerating-turn-receipt-phase pt2) 'decrystallized-dred-fallback)
                       (fx= (self-accelerating-turn-receipt-stale-l0-hits pt2) 0)))))
            (for-each epistemic-federation-runtime-close! (list tx-f rx-f)))))
      (for-each emmu-seq-release-all! (list sq1 sq2 sqp sqg1 sqg2))
      (emmu-arena-destroy! ar-s) (emmu-arena-destroy! ar-g)
      (model-destroy! m-s) (model-destroy! m-g))
    (values sas-ok? sas-gain frm-ok? mse-drop-pct jspec-ok? jspec-gain jcryst-ok?)))
