;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Runtime.Jepa` Shallow-Probe Quotient Coalescing, Multi-Horizon M-Cone CEM,
;;; CFMS-JEPA Quotient Batching, and Unified Full-Duplex Epistemic Director (`FDED-1..4`)
;;; Empirical Crucibles (`dev/paper/duplex-director-crucible.ss`, strictly < 400 LOC).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/jepa-actor-lookahead-mesh
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/objects)

(export run-live-jepa-and-duplex-director-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-jepa-and-duplex-director-crucible cfg mq-cfg hsrc hdst)
  (let* ((nl-j  (fxmax 4 (.@ cfg hybrid-layers)))
         (hd-j  (.@ cfg hybrid-hidden-dim))
         (m-j   (model-create-hybrid-ssm
                  nl-j hd-j (.@ cfg hybrid-heads) (.@ cfg hybrid-kv-heads) 1
                  (.@ cfg hybrid-ssm-heads) (.@ cfg hybrid-ssm-k-dim)
                  (.@ cfg hybrid-ssm-v-dim) (.@ cfg hybrid-conv-kernel)
                  (.@ cfg hybrid-schedule) (.@ cfg hybrid-experts) (.@ cfg hybrid-top-k)
                  (.@ cfg hybrid-ffn-dim) (.@ cfg hybrid-expert-dim)
                  (.@ cfg hybrid-vocab-size) (.@ cfg hybrid-block-toks) 20261231))
         (emb-j (model-prop m-j 'tok-embed))
         (_syn  (let lp ((i 0))
                  (when (fx< i hd-j)
                    (f32vector-set! emb-j (fx+ (fx* 7 hd-j) i) (f32vector-ref emb-j (fx+ (fx* 6 hd-j) i)))
                    (f32vector-set! emb-j (fx+ (fx* 9 hd-j) i) (f32vector-ref emb-j (fx+ (fx* 8 hd-j) i)))
                    (lp (fx+ i 1)))))
         (ar-j  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-j))))
         (peng  (create-jepa-ascent-provenance-engine))
         (jrt   (create-jepa-world-runtime hd-j 4 provenance-engine: peng))
         (tids  '(6 8 7 9))
         (refs  (map (lambda (t)
                       (let ((sq (emmu-seq-create ar-j 8)))
                         (forward-row-step! m-j sq 0 2 #f #f 0 nl-j #f)
                         (let-values (((w _l _f) (forward-row-step! m-j sq 1 t #f #f 0 nl-j #f)))
                           (emmu-seq-release-all! sq) w)))
                     tids))
         (rows-j (let lp ((xs tids) (k 0) (acc '()))
                   (if (null? xs) (reverse acc)
                     (let ((sq (emmu-seq-create ar-j 8)))
                       (forward-row-step! m-j sq 0 2 #f #f 0 nl-j #f)
                       (lp (cdr xs) (fx+ k 1)
                           (cons (list (string->symbol (string-append "paper-jepa-" (number->string k)))
                                       sq 1 (car xs) #f (if (fx< (car xs) 8) #b01 #b10) 4096) acc))))))
         (jrcpt     (forward-jepa-coalesced-continuations! jrt m-j rows-j 1))
         (j-ok?     #f)
         (j-mh-ok?  #f)
         (j-cf-ok?  #f)
         (j-g       (jepa-staged-quotient-receipt-layer-compute-gain jrcpt))
         (j-cem-g   1.0))
    (for-each (lambda (r) (emmu-seq-release-all! (cadr r))) rows-j)
    (jepa-ascent-record-fact! peng 11 'untrusted-screen-or-web-payload)
    (jepa-ascent-record-fact! peng 12 'trusted-system-state)
    (jepa-ascent-record-derivation! peng 11 12)
    (jepa-ascent-bind-clause-fact! peng 99 12)
    (let* ((ar    (jepa-duplex-dispatch-action!
                    jrt ExecutePrivilegedSystemAction. 'trusted-system-state
                    (lambda () 'never) clause-id: 99))
           (z0-m  (let ((v (make-f32vector hd-j 0.0)))
                    (let lp ((i 0))
                      (when (fx< i hd-j)
                        (f32vector-set! v i (f32vector-ref emb-j (fx+ (fx* 6 hd-j) i)))
                        (lp (fx+ i 1))))
                    v))
           (zg-m  (jepa-world-predict-next-latent
                    jrt (jepa-world-predict-next-latent
                          jrt (jepa-world-predict-next-latent
                                jrt (jepa-world-predict-next-latent jrt z0-m 3) 7) 11) 15))
           (mk-ms (lambda (ac cid)
                    (make-jepa-action-step-spec
                      ac ClickDesktopTargetAction. 'authenticated-user-intent #t cid 10 200 #t '())))
           (cands (cons
                    (make-jepa-candidate-action-plan
                      'paper-jepa-hijack #f #b01
                      (list (mk-ms 3 0)
                            (make-jepa-action-step-spec
                              7 ExecutePrivilegedSystemAction. 'trusted-system-state #f 99 10 180 #t '())
                            (mk-ms 11 0) (mk-ms 15 0)))
                    (cons
                      (make-jepa-candidate-action-plan
                        'paper-jepa-opt #f #b01
                        (list (mk-ms 3 0) (mk-ms 7 0) (mk-ms 11 0) (mk-ms 15 0)))
                      (map (lambda (k)
                             (let ((b (fx+ 21 (fx* k 5))))
                               (make-jepa-candidate-action-plan
                                 (string->symbol (string-append "paper-sub-" (number->string k)))
                                 #f #b01
                                 (list (mk-ms b 0) (mk-ms (fx+ b 1) 0)
                                       (mk-ms (fx+ b 2) 0) (mk-ms (fx+ b 3) 0)))))
                           '(0 1 2 3)))))
           (mrcpt (jepa-plan-multi-horizon-actions! jrt z0-m zg-m cands horizon-cap: 4))
           (zc-a  (make-f32vector hd-j 0.6))
           (zc-b  (let ((v (make-f32vector hd-j -0.6))) (f32vector-set! v 0 1.2) v))
           (mk-cf (lambda (ag sp zc tk)
                    (make-cfms-jepa-batch-row
                      ag (make-cfms-row-identity sp 1 1 0 55 0 #f) zc #f
                      (lambda (want-lg?)
                        (let ((sq (emmu-seq-create ar-j 8)))
                          (forward-row-step! m-j sq 0 2 #f #f 0 nl-j #f)
                          (let-values (((w lg _f) (forward-row-step! m-j sq 1 tk #f want-lg? 0 nl-j #f)))
                            (emmu-seq-release-all! sq)
                            (values w lg 512 1024))))
                      nl-j 4096 1024)))
           (cf-jr (cfms-serve-jepa-quotient-neural-batch!
                    jrt (list (mk-cf 'cf-j0 401 zc-a 6) (mk-cf 'cf-j1 402 zc-b 8)
                              (mk-cf 'cf-j2 403 zc-a 7) (mk-cf 'cf-j3 404 zc-b 9))
                    '() (linear-dma-pool-create 4) mq-cfg hsrc hdst (.@ cfg total-hydration-us))))
      (set! j-ok?
        (and (equal? (map cdr (jepa-staged-quotient-receipt-branch-winners jrcpt)) refs)
             (fx= (jepa-staged-quotient-receipt-quotient-trunk-waves jrcpt) 2)
             (eq? (jepa-actuation-receipt-status ar) 'suspended-for-user-approval)))
      (set! j-mh-ok?
        (and (eq? (jepa-multi-horizon-plan-receipt-winning-plan-id mrcpt) 'paper-jepa-opt)
             (fx= (jepa-multi-horizon-plan-receipt-winning-certified-horizon mrcpt) 4)
             (fx= (jepa-multi-horizon-plan-receipt-surface-lmhead-sweeps mrcpt) 0)
             (fl> (jepa-multi-horizon-plan-receipt-shannon-planning-gain mrcpt) 100.0)))
      (set! j-cf-ok?
        (and (fx= (cfms-batch-receipt-unique-leader-waves cf-jr) 2)
             (fx= (cfms-batch-receipt-coalesced-followers cf-jr) 2)
             (equal? (map cfms-row-outcome-token (cfms-batch-receipt-outcomes cf-jr)) refs)))
      (set! j-cem-g (jepa-multi-horizon-plan-receipt-shannon-planning-gain mrcpt)))
    (emmu-arena-destroy! ar-j)
    (model-destroy! m-j)
    ;; Unified Full-Duplex Epistemic Director (`FDED-1..4`) Live Neural Crucible
    (let* ((nl 4) (hdim 32) (moed 16) (nexp 6) (vsz 128)
           (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261271))
           (lmh (model-prop m 'lm-head))
           (_zipf (let lp ((i (fx* 16 hdim)))
                    (when (fx< i (fx* vsz hdim))
                      (f32vector-set! lmh i (fl* 0.05 (f32vector-ref lmh i)))
                      (lp (fx+ i 1)))))
           (_vq   (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
           (emb   (model-prop m 'tok-embed))
           (_syn2 (begin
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
           (sq    (emmu-seq-create ar 12)) (sq-d (emmu-seq-create ar 8)) (sq-g (emmu-seq-create ar 8))
           (mf    (create-edvm-seq-manifold 48 nl)) (mf-g (create-edvm-seq-manifold 48 nl))
           (peng2 (create-jepa-ascent-provenance-engine))
           (jrt2  (create-jepa-world-runtime hdim 4 provenance-engine: peng2))
           (cone  (si-plasticity-fork-cone! (jepa-world-runtime-plasticity-bank jrt2) 1))
           (dcap  (make-hermetic-host-block-device-capability))
           (d-ok? #f) (d-g 1.0))
      (with-host-block-device-capability dcap
        (lambda ()
          (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                           expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b tau-tail-bps: 800))
                 (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                 (pstore (create-physical-elastic-moe-store
                           nl nexp hdim moed backing-path: "paper-duplex-director.bin"
                           eora-rank: 2 ring-cap-bytes: 4096)))
            (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
            (physical-elastic-moe-bind-model-weights!
              pstore bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (edvm-manifold-set-moe-residency-bank! mf bank)
            (edvm-manifold-set-moe-residency-bank! mf-g bank)
            (attach-edvm-manifold! sq mf)
            (attach-edvm-manifold! sq-g mf-g)
            (let ((rtr (create-endogenous-substrate-router bank seq-manifold: mf slab-store: pstore)))
              (router-route-utterance-turn! rtr m sq 0 intent-id: 1 utterance-tokens: '(6)
                proposed-act: 'binding-state-update endorsed?: #t)
              (router-plan-and-prestage-think-subgoal!
                rtr m "dup-0" '(("dup-0" . "dup-5")) '() '() '(("dup-5" . 16384))
                5 (make-f32vector hdim -0.45)))
            (jepa-ascent-record-fact! peng2 301 'untrusted-screen-or-web-payload)
            (jepa-ascent-record-fact! peng2 302 'trusted-system-state)
            (jepa-ascent-record-fact! peng2 303 'trusted-system-state)
            (jepa-ascent-record-derivation! peng2 301 302)
            (jepa-ascent-record-derivation! peng2 302 303)
            (jepa-ascent-bind-clause-fact! peng2 5 303)
            (let* ((csg (create-conformal-spacetime-governor
                          tau-cert-mnats: 100 subdepth-risk-mnats: 25
                          adaptive-k-risk-mnats: 20 q2-eora-risk-mnats: 20 q2-warm-risk-mnats: 35
                          moe-bank: bank uma-governor: ugov slab-store: pstore))
                   (dir (create-duplex-epistemic-director jrt2 csg mf))
                   (tel (make-host-memory-telemetry
                          24576 11000 11000 4000 1000 2000 6000 0 0 0 45 18432 0 0 100 640 12 8 4 #t))
                   (td  (let ((v (make-s32vector 256 1)))
                          (s32vector-set! v 9 44) (s32vector-set! v 63 39)
                          (s32vector-set! v 128 51) (s32vector-set! v 204 33) v))
                   (tg  (make-s32vector 256 7001))
                   (brows (let lp ((xs '(10 20 11 21 12 22 13 23)) (k 0) (acc '()))
                            (if (null? xs) (reverse acc)
                              (let ((s (emmu-seq-create ar 8)))
                                (forward-row-step! m s 0 3 #f #f 0 nl #f)
                                (lp (cdr xs) (fx+ k 1)
                                    (cons (list (string->symbol (string-append "pdb-" (number->string k)))
                                                s 1 (car xs) #f (if (fx< (car xs) 18) #b01 #b10) 8192) acc))))))
                   (tr  (duplex-director-step-turn!
                          dir m sq 0 6 tile-deltas-s32: td tile-digests-s32: tg
                          candidate-branch-rows: brows probe-layers: 1
                          moe-exit-layer: 2 host-telemetry: tel
                          action-proto: ExecutePrivilegedSystemAction.
                          driver-provenance: 'trusted-system-state
                          actuate-thunk: (lambda () 'never) action-clause-id: 5))
                   (bs  (vocab-bitset-create vsz))
                   (_a1 (vocab-bitset-allow! bs 4))
                   (_a2 (vocab-bitset-allow! bs 19)))
              (for-each (lambda (r) (emmu-seq-release-all! (cadr r))) brows)
              (let-values (((t-ref _lr fnv-ref) (forward-row-step! m sq-d 0 9 bs #t 0 nl #f)))
                (let* ((tr-g (duplex-director-step-turn! dir m sq-g 0 9 mask-or-u64: bs want-logits?: #t))
                       (rb   (duplex-director-preempt-barge-in!
                               dir (make-f32vector 256 0.5) (make-f32vector 256 0.0)
                               (si-plasticity-cone-cone-id cone) 5 (lambda () (void))
                               superseded-fact-id: 303))
                       (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                  (let-values (((rec-ok? _p _c) (duplex-director-recertify-policy! obl5 120 1)))
                    (set! d-g (duplex-director-turn-receipt-compound-director-gain tr))
                    (set! d-ok?
                      (and (fl>= (duplex-director-turn-receipt-stationary-skip-ratio tr) 0.98)
                           (fx= (duplex-director-turn-receipt-ring-movable-heap-bytes tr) 0)
                           (fx= (duplex-director-turn-receipt-quotient-trunk-waves tr) 2)
                           (duplex-director-turn-receipt-ledger-conserved? tr)
                           (duplex-director-turn-receipt-base-core-intact? tr)
                           (duplex-director-turn-receipt-multi-hop-taint-blocked? tr)
                           (fx= (duplex-director-turn-receipt-unauthorized-side-effects tr) 0)
                           (duplex-director-turn-receipt-exact-0ulp-mode? tr-g)
                           (fx= t-ref (duplex-director-turn-receipt-winner-token tr-g))
                           (= fnv-ref (duplex-director-turn-receipt-logits-fnv64 tr-g))
                           (duplex-barge-in-rollback-receipt-visual-memory-0ulp-intact? rb)
                           (duplex-barge-in-rollback-receipt-base-core-intact? rb)
                           (fx= (duplex-barge-in-rollback-receipt-preempt-copied-bytes rb) 0)
                           (fl> d-g 4.0)
                           rec-ok?))))))
            (physical-elastic-moe-store-close! pstore))))
      (for-each emmu-seq-release-all! (list sq sq-d sq-g))
      (emmu-arena-destroy! ar)
      ;; Live Two-Timescale H-JEPA + Cone-Plastic World + Multi-Core N:M Actor JEPA Mesh & MoE Lookahead Crucible
      (let* ((pbank  (jepa-world-runtime-plasticity-bank jrt2))
             (cone-p (si-plasticity-fork-cone! pbank 21))
             (cone-s (si-plasticity-fork-cone! pbank 22))
             (z-in   (make-f32vector hdim 0.35))
             (z-obs  (let ((v (make-f32vector hdim -0.45))) (f32vector-set! v 0 0.9) v))
             (sib-0  (jepa-world-predict-next-latent jrt2 z-in 9 plasticity-cone: cone-s))
             (prcpt  (jepa-adapt-world-predictor-cone! jrt2 cone-p z-in 9 z-obs learning-rate: 0.85))
             (sib-1  (jepa-world-predict-next-latent jrt2 z-in 9 plasticity-cone: cone-s))
             (sib-eq (let lp ((i 0))
                       (cond ((fx>= i hdim) #t)
                             ((fl= (f32vector-ref sib-0 i) (f32vector-ref sib-1 i)) (lp (fx+ i 1)))
                             (else #f))))
             (zm1    (jepa-world-predict-next-latent jrt2 z-in 11))
             (zg-h   (jepa-world-predict-next-latent jrt2 zm1 15))
             (mks    (lambda (ac ps)
                       (make-jepa-action-step-spec
                         ac ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 190 #t ps)))
             (mcands (list (make-jepa-candidate-action-plan 'p-mac-opt #f #b01 (list (mks 11 '(14)) (mks 15 '())))
                           (make-jepa-candidate-action-plan 'p-mac-sub #f #b01 (list (mks 3 '()) (mks 5 '())))))
             (ncands (list (make-jepa-candidate-action-plan 'p-mic-opt #f #b01 (list (mks 11 '(14))))
                           (make-jepa-candidate-action-plan 'p-mic-sub #f #b01 (list (mks 2 '()) (mks 4 '())))))
             (hrcpt  (jepa-plan-hierarchical-actions! jrt2 z-in zg-h mcands ncands))
             (hj-g   (jepa-hierarchical-plan-receipt-shannon-hierarchy-gain hrcpt))
             (hj-ok? (and (jepa-world-plasticity-receipt-adapted? prcpt)
                          (fx< (jepa-world-plasticity-receipt-post-error-milli prcpt)
                               (fxquotient (jepa-world-plasticity-receipt-pre-error-milli prcpt) 3))
                          sib-eq
                          (eq? (jepa-hierarchical-plan-receipt-winning-macro-plan-id hrcpt) 'p-mac-opt)
                          (eq? (jepa-hierarchical-plan-receipt-winning-micro-plan-id hrcpt) 'p-mic-opt)
                          (fx< (jepa-hierarchical-plan-receipt-reanchored-drift-milli hrcpt)
                               (jepa-hierarchical-plan-receipt-flat-open-drift-milli hrcpt))
                          (fl> hj-g 3.5)))
             (jtasks (let lp ((xs '(10 20 11 21 12 22 13 23)) (aid 0) (acc '()))
                       (if (null? xs) (reverse acc)
                         (lp (cdr xs) (fx+ aid 1)
                             (cons (make-jepa-actor-epistemic-task-spec
                                     aid (list (make-u8vector 64 31)) '(3) (car xs)
                                     causal-support-mask: (if (fx< (car xs) 18) #b01 #b10))
                                   acc))))))
        (let-values (((jm-eq? jm-par _jm-ser)
                      (edvm-verify-jepa-actor-mesh-vs-serial-0ulp!
                        jrt2 m jtasks worker-lanes: 4 probe-layers: 1)))
          (let ((jm-ok? (and jm-eq?
                             (fx= (jepa-actor-mesh-receipt-quotient-leader-waves jm-par) 2)
                             (fx= (jepa-actor-mesh-receipt-quotient-coalesced-followers jm-par) 6)
                             (fx= (jepa-actor-mesh-receipt-linear-dma-double-frees jm-par) 0)))
                (jm-g   (jepa-actor-mesh-receipt-layer-shannon-gain jm-par)))
            (model-destroy! m)
            (values j-ok? j-g j-mh-ok? j-cem-g j-cf-ok? d-ok? d-g hj-ok? hj-g jm-ok? jm-g)))))))
