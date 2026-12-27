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
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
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
        :tao3k/kontinuum/runtime/edvm/federated-async-refinement-mesh)

(export run-live-self-accelerating-and-federated-refinement-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-self-accelerating-and-federated-refinement-crucible)
  (let* ((dcap  (make-hermetic-host-block-device-capability))
         (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (sas-ok? #f) (sas-gain 1.0)
         (frm-ok? #f) (mse-drop-pct 0.0))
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
            (intent-moe-bind-user-intent! bank 1 'coding '(2 3))
            (uma-coexist-sync-telemetry! ugov bank target-bytes-override: (* nl 3 exp-b))
            (for-each (lambda (s) (attach-edvm-manifold! s mf)) (list sq1 sq2 sq3 sq4))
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
           (m     (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 96 4 20261291))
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
            (intent-moe-bind-user-intent! bank 1 'coding '(2 3 4))
            (let llp ((l 0))
              (when (fx< l nl)
                (for-each (lambda (e) (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))) '(2 3 4))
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
                           (physical-elastic-moe-transition-slot! pstore 0 2 'q2-eora 'cold-unloaded)
                           (physical-elastic-moe-transition-slot! pstore 1 3 'q2-eora 'q2-warm)
                           (edvm-run-actor-epistemic-mesh! m tasks worker-lanes: 2))))
                   (fr (edvm-run-federated-split-merkle-and-byzantine-handoff!
                         ar-s sq-s ar-d sq-d cpool m sq-p tx-fed
                         m-gqa mf-g sg-g rx-wide m-mla mf-m sg-m rx-tie m-byz mf-b sg-b rx-byz
                         'paper-fed-lemma '#(#x1234 #x2345 #x3456 #x4567 #x5678 #x6789) 2 0 5)))
              (let-values (((rec-ok? _p _c) (edvm-recertify-federated-refinement-policy! obl5 3 500)))
                (let ((w0 (concurrent-eora-refinement-receipt-warm-frobenius-sq-err er))
                      (e1 (concurrent-eora-refinement-receipt-eora-frobenius-sq-err er)))
                  (set! mse-drop-pct (if (fl> w0 0.0) (fl* 100.0 (fl/ (fl- w0 e1) w0)) 0.0))
                  (set! frm-ok?
                    (and rec-ok?
                         (fx= (concurrent-eora-refinement-receipt-commits-installed er) 10)
                         (fx= (concurrent-eora-refinement-receipt-aba-stale-rejected er) 2)
                         (fx= (concurrent-eora-refinement-receipt-aba-stale-overwrites er) 0)
                         (concurrent-eora-refinement-receipt-distortion-strictly-reduced? er)
                         (federated-handoff-mesh-receipt-split-merkle-bit-identical? fr)
                         (federated-handoff-mesh-receipt-cross-arch-e-iso-rejected? fr)
                         (federated-handoff-mesh-receipt-honest-wide-mounted-zero-gpu? fr)
                         (federated-handoff-mesh-receipt-honest-tie-quarantined? fr)
                         (fx= (federated-handoff-mesh-receipt-honest-false-slashes fr) 0)
                         (federated-handoff-mesh-receipt-byzantine-slashed? fr)
                         (fx= (federated-handoff-mesh-receipt-byzantine-mounts fr) 0)
                         (fl> mse-drop-pct 5.0))))))
            (for-each epistemic-federation-runtime-close! (list tx-fed rx-wide rx-tie rx-byz))
            (physical-elastic-moe-store-close! pstore))))
      (for-each emmu-seq-release-all! (list sq-s sq-d sq-p))
      (emmu-arena-destroy! ar-s) (emmu-arena-destroy! ar-d)
      (for-each model-destroy! (list m m-gqa m-mla m-byz)))
    (values sas-ok? sas-gain frm-ok? mse-drop-pct)))
