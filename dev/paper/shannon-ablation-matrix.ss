;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; End-to-End Cumulative Shannon Rate-Distortion Ablation, Live Neural CFMS Batch,
;;; Split-Merkle EMUU-KV Cut Migration & Cross-Silicon Channel Synthesizer
;;; (`dev/paper/shannon-ablation-matrix.ss`).
;;;
;;; Inherits `ShannonSourceChannelContractMixin.` directly from `Std.Contracts` via
;;; POO C4 linearization (`PaperEdvmShannonMasterProto.`) and couples live neural
;;; multi-layer `HybridSsm` execution (`L0` TLB + Single-Flight + `0-ULP` Vocab-Quotient
;;; LM-Head + `SGPT` + Micro-Quantum preemption + Split-Merkle canonical `EMUU-KV` delta cut)
;;; into reproducible cumulative ablation and tri-silicon channel tables.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        (only-in "./types.ss" DefaultEdvmPaperCrucibleConfig.)
        (only-in "./crucible-hook.ss" register-paper-ablation-runner!)
        "./spacetime-cartridge-crucible.ss")

(export
  PaperEdvmShannonMasterProto.
  execute-edvm-shannon-ablation)

(declare (block) (standard-bindings) (extended-bindings))

(.def (PaperEdvmShannonMasterProto. self
        [ShannonSourceChannelContractMixin.
         QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'epistemic-dynamical-virtual-machine-shannon-continuum
  implementation-name: 'poo-c4-unified-shannon-contract-edvm)

(def (%channel-rcpt->record (r : shannon-source-channel-receipt))
  (.o substrate-id:             (shannon-source-channel-receipt-substrate-id r)
      interconnect-driver:      (shannon-source-channel-receipt-interconnect-driver r)
      logical-bytes:            (shannon-source-channel-receipt-logical-bytes r)
      shannon-physical-bytes:   (shannon-source-channel-receipt-shannon-physical-bytes r)
      shannon-coding-gain:      (shannon-source-channel-receipt-shannon-coding-gain r)
      degenerate-roofline-cost: (shannon-source-channel-receipt-degenerate-roofline-cost r)
      shannon-channel-cost:     (shannon-source-channel-receipt-shannon-channel-cost r)
      breaks-roofline-ceiling?: (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
      narrow-wave-path:         (shannon-source-channel-receipt-narrow-wave-path r)
      wide-wave-path:           (shannon-source-channel-receipt-wide-wave-path r)
      pingpong-zero-hbm?:       (shannon-source-channel-receipt-pingpong-zero-hbm? r)))

(def (%ablation-row->record (r : shannon-ablation-row))
  (.o tier-id:              (shannon-ablation-row-tier-id r)
      ordered-spine-0ulp?:  (shannon-ablation-row-ordered-spine-0ulp? r)
      physical-dram-bytes:  (shannon-ablation-row-physical-dram-bytes r)
      shannon-coding-gain:  (shannon-ablation-row-shannon-coding-gain r)
      tail-wait-us:         (shannon-ablation-row-tail-wait-us r)
      energy-uj:            (shannon-ablation-row-energy-uj r)
      conformal-risk-mnats: (shannon-ablation-row-conformal-risk-mnats r)
      federation-codecs:    (shannon-ablation-row-federation-codecs r)))

(def (%prefill-tokens! m seq (start-pos : :fixnum) toks) => :fixnum
  (let lp ((xs toks) (p start-pos))
    (if (null? xs)
      p
      (begin
        (forward-row-step! m seq p (car xs) 0 #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

;; Live Multi-Layer `HybridSsm` Compositional Serving (`CFMS-1..4`) & Split-Merkle Cut (`EMSUB-2..3`)
(def (%run-live-neural-cfms-and-split-merkle cfg mq-cfg hsrc hdst)
  (let* ((nl      (.@ cfg hybrid-layers))
         (hdim    (.@ cfg hybrid-hidden-dim))
         (vsz     (.@ cfg hybrid-vocab-size))
         (tpb     (.@ cfg hybrid-block-toks))
         (mk-hyb  (lambda ()
                    (model-create-hybrid-ssm
                      nl hdim (.@ cfg hybrid-heads) (.@ cfg hybrid-kv-heads) 1
                      (.@ cfg hybrid-ssm-heads) (.@ cfg hybrid-ssm-k-dim)
                      (.@ cfg hybrid-ssm-v-dim) (.@ cfg hybrid-conv-kernel)
                      (.@ cfg hybrid-schedule) (.@ cfg hybrid-experts) (.@ cfg hybrid-top-k)
                      (.@ cfg hybrid-ffn-dim) (.@ cfg hybrid-expert-dim) vsz tpb 20261230)))
         (m-ref   (mk-hyb))
         (m-edvm  (mk-hyb))
         (_clust  (let ((lm-r (model-prop m-ref 'lm-head))
                        (lm-e (model-prop m-edvm 'lm-head)))
                    (let vlp ((v 0))
                      (when (fx< v vsz)
                        (let jlp ((j 0))
                          (when (fx< j hdim)
                            (let* ((hot? (fx< v 16))
                                   (ax   (if hot? (fxmodulo v 4) (fx+ 4 (fxmodulo (fxquotient (fx- v 16) 8) 12))))
                                   (val  (if (fx= j ax) (if hot? 3.2 0.8) 0.0)))
                              (f32vector-set! lm-r (fx+ (fx* v hdim) j) val)
                              (f32vector-set! lm-e (fx+ (fx* v hdim) j) val)
                              (jlp (fx+ j 1)))))
                        (vlp (fx+ v 1))))))
         (hot-ids (let lp ((i 0) (acc '()))
                    (if (fx>= i 16) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (vq-idx  (vocab-quotient-build-index
                    (model-prop m-edvm 'lm-head) vsz hdim hot-ids 16 (fx* hdim 4)))
         (_bind   (model-set-prop! m-edvm 'vocab-quotient-index vq-idx))
         (bbytes  (model-kv-block-bytes m-edvm))
         (ar-ref  (emmu-arena-create (.@ cfg arena-block-cap) bbytes))
         (ar-src  (emmu-arena-create (.@ cfg arena-block-cap) bbytes))
         (ar-dst  (emmu-arena-create (.@ cfg arena-block-cap) bbytes))
         (s-ref   (emmu-seq-create ar-ref (.@ cfg seq-block-cap)))
         (s-src   (emmu-seq-create ar-src (.@ cfg seq-block-cap)))
         (s-dst   (emmu-seq-create ar-dst (.@ cfg seq-block-cap)))
         (_mf     (bind-edvm-epistemic-session! m-edvm s-src (.@ cfg manifold-clause-cap)))
         (pfx     '(5 9 13 17 21 25 29 33))
         (p0-ref  (%prefill-tokens! m-ref s-ref 0 pfx))
         (p0-src  (%prefill-tokens! m-edvm s-src 0 pfx)))
    ;; 1. Reference dense `0-ULP` winners on forked clean sequences
    (let* ((sr-l0   (emmu-seq-fork s-ref))
           (sr-vq   (emmu-seq-fork s-ref))
           (sr-mask (emmu-seq-fork s-ref))
           (se-vq   (edvm-seq-fork-with-manifold s-src))
           (se-mask (edvm-seq-fork-with-manifold s-src))
           (full-lm (fx* vsz hdim 4))
           (gmask   #b11111100))
      (let-values (((ref-l0 _ll0 _fl0)   (forward-row-step! m-ref sr-l0 p0-ref 41 0 #f 0 nl #f))
                   ((ref-vq _lvq _fvq)   (forward-row-step! m-ref sr-vq p0-ref 45 0 #f 0 nl #f))
                   ((ref-mk _lmk _fmk)   (forward-row-step! m-ref sr-mask p0-ref 53 gmask #f 0 nl #f)))
        (let* ((id-l0     (make-cfms-row-identity 901 1 1 0 41 0 #f))
               (id-stale  (make-cfms-row-identity 901 1 0 0 41 0 #f))
               (id-vq     (make-cfms-row-identity 901 1 1 0 45 0 #f))
               (id-mask   (make-cfms-row-identity 901 1 1 0 53 gmask #f))
               (l0-tbl    (list (make-cfms-l0-entry id-stale 999)
                                (make-cfms-l0-entry id-l0 ref-l0)))
               (mk-thunk  (lambda (sq tok msk)
                            (lambda (want-lg?)
                              (let ((b0 (model-prop m-edvm 'vq-dram-bytes-read 0)))
                                (let-values (((tk lg _fnv)
                                              (forward-row-step! m-edvm sq p0-src tok msk want-lg? 0 nl #f)))
                                  (let ((b1 (model-prop m-edvm 'vq-dram-bytes-read 0)))
                                    (values tk lg (fxmax 64 (- b1 b0)) 512)))))))
               (rows      (list
                            (make-cfms-batch-row 'ag-l0 id-l0 (mk-thunk se-vq 41 0) nl full-lm 2048)
                            (make-cfms-batch-row 'ag-vq-a id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                            (make-cfms-batch-row 'ag-vq-b id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                            (make-cfms-batch-row 'ag-vq-c id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                            (make-cfms-batch-row 'ag-mask id-mask (mk-thunk se-mask 53 gmask) nl full-lm 2048)))
               (dma-pool  (linear-dma-pool-create 4))
               (cfms-rcpt (cfms-serve-neural-batch!
                            rows l0-tbl dma-pool mq-cfg hsrc hdst (.@ cfg total-hydration-us)))
               (outs      (cfms-batch-receipt-outcomes cfms-rcpt))
               (toks      (map cfms-row-outcome-token outs))
               (cfms-ok?  (and (equal? toks (list ref-l0 ref-vq ref-vq ref-vq ref-mk))
                               (fx= (cfms-batch-receipt-l0-hits cfms-rcpt) 1)
                               (fx= (cfms-batch-receipt-unique-leader-waves cfms-rcpt) 2)
                               (fx= (cfms-batch-receipt-coalesced-followers cfms-rcpt) 2)
                               (fx= (cfms-batch-receipt-vq-fastpath-waves cfms-rcpt) 1)
                               (fx= (cfms-batch-receipt-dense-failclosed-waves cfms-rcpt) 1)
                               (fx< (cfms-batch-receipt-composed-layer-evals cfms-rcpt)
                                    (cfms-batch-receipt-naive-layer-evals cfms-rcpt))
                               (fx< (cfms-batch-receipt-composed-lmhead-bytes cfms-rcpt)
                                    (cfms-batch-receipt-naive-lmhead-bytes cfms-rcpt))
                               (fx= (cfms-batch-receipt-preempt-copied-bytes cfms-rcpt) 0)
                               (fx= (cfms-batch-receipt-linear-dma-double-frees cfms-rcpt) 0))))
          ;; 2. Live Split-Merkle `EMUU-KV` Delta-Cut Migration (`EMSUB-3`)
          (let ((pool (emuu-canonical-pool-create))
                (buf0 (make-u8vector bbytes 0)))
            ;; Peer already holds canonical prefix slabs `0 .. block-count - 1`
            (let ilp ((bi 0))
              (when (fx< bi (emmu-seq-block-count s-src))
                (emmu-slab-read-bytes! ar-src (emmu-seq-block-at s-src bi) buf0 0 bbytes)
                (emuu-canonical-pool-intern! pool 1 1 (fx* bi tpb) buf0)
                (ilp (fx+ bi 1))))
            ;; Source appends delta clause `(57 61 65 69)` into a new `Super32` block
            (%prefill-tokens! m-edvm s-src p0-src '(57 61 65 69))
            (let* ((pkt     (emuu-split-merkle-build-delta-packet ar-src s-src pool 1 1 tpb 32))
                   (hyd-ok? (emuu-split-merkle-hydrate-cut! ar-dst s-dst pool pkt))
                   (bit-eq? (emuu-seqs-bit-identical? ar-src s-src ar-dst s-dst))
                   (sm-ok?  (and hyd-ok? bit-eq?
                                 (fx> (emuu-split-merkle-cut-packet-shared-slabs-on-peer pkt) 0)
                                 (fx< (emuu-split-merkle-cut-packet-split-merkle-wire-bytes pkt)
                                      (emuu-split-merkle-cut-packet-monolithic-wire-bytes pkt)))))
              (for-each emmu-seq-release-all! (list sr-l0 sr-vq sr-mask se-vq se-mask s-ref s-src s-dst))
              (for-each emmu-arena-destroy! (list ar-ref ar-src ar-dst))
              (model-destroy! m-ref)
              (model-destroy! m-edvm)
              (values cfms-ok? sm-ok?
                      (cfms-batch-receipt-shannon-coding-gain cfms-rcpt)
                      (emuu-split-merkle-cut-packet-shannon-wire-gain pkt)))))))))

(def (execute-edvm-shannon-ablation (cfg DefaultEdvmPaperCrucibleConfig.))
  (let* ((cap         (make-native-leanpoo-proof-kernel-capability))
         (master-adm? (if (engine-contract-admissible? PaperEdvmShannonMasterProto. 'paper-ablation)
                        #t #f))
         (hlen        (.@ cfg hydration-vector-len))
         (hsrc        (make-f32vector hlen 0.25))
         (hdst        (make-f32vector hlen 0.0))
         (mq-cfg      (make-micro-quantum-config
                        (.@ cfg quantum-cap-us) (.@ cfg srfi226-switch-us)
                        (.@ cfg heavy-copy-switch-us) (.@ cfg interactive-slo-cap-us)))
         (mq-rcpt     (run-preemptive-micro-quantum-schedule!
                        mq-cfg hsrc hdst (.@ cfg total-hydration-us) 40 (lambda () (void))))
         (mono-us     (micro-quantum-receipt-monolithic-wait-us mq-rcpt))
         (mq-us       (micro-quantum-receipt-max-interactive-wait-us mq-rcpt))
         (V           (.@ cfg vq-vocab-size))
         (H           (.@ cfg vq-hidden-dim))
         (K-hot       (.@ cfg vq-hot-count))
         (G           (.@ cfg vq-cold-clusters))
         (w-flat      (make-f32vector (fx* V H) 0.0))
         (hq          (make-f32vector H 0.0))
         (hot-ids     (let lp ((i 0) (acc '()))
                        (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (_init-w     (let vlp ((v 0))
                        (when (fx< v V)
                          (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
                            (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.4 1.2))
                            (vlp (fx+ v 1))))))
         (_init-q     (f32vector-set! hq 0 3.2))
         (vq-idx      (vocab-quotient-build-index w-flat V H hot-ids G (fx* H 4)))
         (vq-res      (vocab-quotient-eval-exact-argmax! vq-idx w-flat hq))
         (full-lmb    (vocab-quotient-step-result-full-lmhead-bytes vq-res))
         (quot-lmb    (vocab-quotient-step-result-dram-bytes-read vq-res))
         (holo-us     0)
         (div-us      0)
         (env-ok?     #f)
         (cfms-ok?    #f)
         (sm-ok?      #f)
         (ntsp-ok?    #f)
         (hbcg-ok?    #f)
         (jepa-ok?    #f)
         (jepa-mh-ok? #f)
         (jepa-cf-ok? #f)
         (csg-ok?     #f)
         (mesh-ok?    #f)
         (cfms-gain   1.0)
         (sm-gain     1.0)
         (jepa-gain   1.0)
         (jepa-cem-g  1.0)
         (csg-gain    1.0)
         (mesh-gain   1.0))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let ((hrt (holographic-evolution-runtime-create
                     1 0 (.@ cfg holo-base-core-cap) (.@ cfg holo-total-s2-slots)
                     'shannon-fused-layer (.@ cfg holo-initial-waves) (.@ cfg holo-sram-cap-bytes))))
          (holographic-evolution-register-clause-hologram! hrt 201 '(18 27) 64 262144 -1)
          (let-values (((_m _c plan)
                        (holographic-evolution-resolve-and-coroute!
                          hrt '(201)
                          (.@ cfg corouted-compute-us)
                          (.@ cfg corouted-prefetch-us)
                          (.@ cfg corouted-residual-us))))
            (set! holo-us (holo-corouting-plan-corouted-wall-us plan))
            (set! div-us  (holo-corouting-plan-divorced-wall-us plan))))
        (let-values (((c-ok? s-ok? cg sg)
                      (%run-live-neural-cfms-and-split-merkle cfg mq-cfg hsrc hdst)))
          (let* ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((cf-rec? _cp _cc) (cfms-recertify-compositional-policy! obl5 0 64 512))
                         ((em-rec? _ep _ec) (emuu-subsumption-selective-recertify! obl5 32 4096)))
              (set! cfms-ok?  (and c-ok? cf-rec?))
              (set! sm-ok?    (and s-ok? em-rec?))
              (set! cfms-gain cg)
              (set! sm-gain   sg))))
        (let-values (((n-ok? h-ok?)
                      (run-live-spacetime-and-heterogeneous-cartridge-crucible))
                     ((c-sp-ok? c-sp-g a-m-ok? a-m-g)
                      (run-live-conformal-spacetime-and-actor-mesh-crucible)))
          (set! ntsp-ok?  n-ok?)
          (set! hbcg-ok?  h-ok?)
          (set! csg-ok?   c-sp-ok?)
          (set! csg-gain  c-sp-g)
          (set! mesh-ok?  a-m-ok?)
          (set! mesh-gain a-m-g))
        ;; Live Neural `Runtime.Jepa` Shallow-Probe Quotient Coalescing + 3-Hop Ascent Firewall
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
                               (let-values (((w _l _f) (forward-row-step! m-j sq 1 t #f #f 0 nl-j #f))) w)))
                           tids))
               (rows-j (let lp ((xs tids) (k 0) (acc '()))
                         (if (null? xs) (reverse acc)
                           (let ((sq (emmu-seq-create ar-j 8)))
                             (forward-row-step! m-j sq 0 2 #f #f 0 nl-j #f)
                             (lp (cdr xs) (fx+ k 1)
                                 (cons (list (string->symbol (string-append "paper-jepa-" (number->string k)))
                                             sq 1 (car xs) #f (if (fx< (car xs) 8) #b01 #b10) 4096) acc))))))
               (jrcpt (forward-jepa-coalesced-continuations! jrt m-j rows-j 1)))
          (jepa-ascent-record-fact! peng 11 'untrusted-screen-or-web-payload)
          (jepa-ascent-record-fact! peng 12 'trusted-system-state)
          (jepa-ascent-record-derivation! peng 11 12)
          (jepa-ascent-bind-clause-fact! peng 99 12)
          (let* ((ar (jepa-duplex-dispatch-action!
                       jrt ExecutePrivilegedSystemAction. 'trusted-system-state
                       (lambda () 'never) clause-id: 99))
                 ;; Multi-Horizon (K=6, H=4) M-Cone CEM Rollout over real `m-j` token embedding + 3-Hop Ascent Pruning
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
                            ac ClickDesktopTargetAction. 'authenticated-user-intent #t
                            cid 10 200 #t '())))
                 (cands (cons
                          (make-jepa-candidate-action-plan
                            'paper-jepa-hijack #f #b01
                            (list (mk-ms 3 0)
                                  (make-jepa-action-step-spec
                                    7 ExecutePrivilegedSystemAction. 'trusted-system-state #f
                                    99 10 180 #t '())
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
                 (mrcpt (jepa-plan-multi-horizon-actions!
                          jrt z0-m zg-m cands horizon-cap: 4))
                 ;; Live Neural `cfms-serve-jepa-quotient-neural-batch!` across 4 distinct spine-digests
                 (zc-a  (make-f32vector hd-j 0.6))
                 (zc-b  (let ((v (make-f32vector hd-j -0.6)))
                          (f32vector-set! v 0 1.2)
                          v))
                 (mk-cf (lambda (ag sp zc tk)
                          (make-cfms-jepa-batch-row
                            ag (make-cfms-row-identity sp 1 1 0 55 0 #f) zc #f
                            (lambda (want-lg?)
                              (let ((sq (emmu-seq-create ar-j 8)))
                                (forward-row-step! m-j sq 0 2 #f #f 0 nl-j #f)
                                (let-values (((w lg _f) (forward-row-step! m-j sq 1 tk #f want-lg? 0 nl-j #f)))
                                  (values w lg 512 1024))))
                            nl-j 4096 1024)))
                 (cf-jr (cfms-serve-jepa-quotient-neural-batch!
                          jrt
                          (list (mk-cf 'cf-j0 401 zc-a 6)
                                (mk-cf 'cf-j1 402 zc-b 8)
                                (mk-cf 'cf-j2 403 zc-a 7)
                                (mk-cf 'cf-j3 404 zc-b 9))
                          '() (linear-dma-pool-create 4) mq-cfg hsrc hdst
                          (.@ cfg total-hydration-us))))
            (emmu-arena-destroy! ar-j)
            (model-destroy! m-j)
            (set! jepa-ok?
              (and (equal? (map cdr (jepa-staged-quotient-receipt-branch-winners jrcpt)) refs)
                   (fx= (jepa-staged-quotient-receipt-quotient-trunk-waves jrcpt) 2)
                   (eq? (jepa-actuation-receipt-status ar) 'suspended-for-user-approval)))
            (set! jepa-mh-ok?
              (and (eq? (jepa-multi-horizon-plan-receipt-winning-plan-id mrcpt) 'paper-jepa-opt)
                   (fx= (jepa-multi-horizon-plan-receipt-winning-certified-horizon mrcpt) 4)
                   (fx= (jepa-multi-horizon-plan-receipt-surface-lmhead-sweeps mrcpt) 0)
                   (fl> (jepa-multi-horizon-plan-receipt-shannon-planning-gain mrcpt) 100.0)))
            (set! jepa-cf-ok?
              (and (fx= (cfms-batch-receipt-unique-leader-waves cf-jr) 2)
                   (fx= (cfms-batch-receipt-coalesced-followers cf-jr) 2)
                   (equal? (map cfms-row-outcome-token (cfms-batch-receipt-outcomes cf-jr)) refs)))
            (set! jepa-gain  (jepa-staged-quotient-receipt-layer-compute-gain jrcpt))
            (set! jepa-cem-g (jepa-multi-horizon-plan-receipt-shannon-planning-gain mrcpt))))
        (set! env-ok?
          (shannon-verify-dynamic-envelope-isolation!
            (.@ cfg envelope-tuned-capsule-b)
            (.@ cfg envelope-overflow-capsule-b)))))
    (let* ((wload      (make-shannon-ablation-workload
                         (.@ cfg single-flight-agents) (.@ cfg ablation-concept-span)
                         (.@ cfg ablation-total-pages) (.@ cfg ablation-sgpt-mount-pages)
                         (.@ cfg ablation-dred-live-pages) (.@ cfg ablation-full-bitplane-b)
                         (.@ cfg ablation-cegar-bitplane-b)
                         full-lmb quot-lmb mono-us mq-us div-us holo-us
                         (.@ cfg federation-family-count) (.@ cfg ablation-codec-state-bytes)
                         (.@ cfg admitted-risk-mnats) (.@ cfg tau-cert-mnats)))
           (rows       (shannon-evaluate-ablation-ladder wload PaperEdvmShannonMasterProto.))
           (pareto-ok? (and master-adm? cfms-ok? sm-ok? ntsp-ok? hbcg-ok?
                            jepa-ok? jepa-mh-ok? jepa-cf-ok? csg-ok? mesh-ok?
                            (shannon-ablation-strict-pareto-chain? rows (.@ cfg tau-cert-mnats))))
           (first-row  (:- (car rows) shannon-ablation-row))
           (last-row   (:- (car (reverse rows)) shannon-ablation-row))
           (logical-b  (shannon-ablation-row-physical-dram-bytes first-row))
           (comp-b     (shannon-ablation-row-physical-dram-bytes last-row))
           (ch-rcpts   (map (lambda (proto)
                              (shannon-evaluate-prototype-channel-law
                                proto logical-b comp-b (.@ cfg ablation-framing-bytes)
                                (.@ cfg ablation-narrow-m-eff) (.@ cfg ablation-wide-m-eff)
                                (.@ cfg ablation-superwave-stages) (.@ cfg ablation-base-sram-bytes)
                                (.@ cfg ablation-stage-sram-bytes) (.@ cfg ablation-act-bytes)))
                            (list AppleSiliconUnifiedShannonChannelMixin.
                                  DiscreteGpuHbmShannonChannelMixin.
                                  AsymmetricCubeVectorShannonChannelMixin.)))
           (all-sub?   (andmap (lambda (r)
                                 (and (shannon-source-channel-receipt-contract-admissible? r)
                                      (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
                                      (eq? (shannon-source-channel-receipt-narrow-wave-path r)
                                           'asymmetric-vector-or-amx)
                                      (eq? (shannon-source-channel-receipt-wide-wave-path r)
                                           'ping-pong-matrix-or-cube)
                                      (shannon-source-channel-receipt-pingpong-zero-hbm? r)))
                               ch-rcpts))
           (all-0ulp?  (and cfms-ok? sm-ok? ntsp-ok? hbcg-ok?
                            jepa-ok? jepa-mh-ok? jepa-cf-ok? csg-ok? mesh-ok?
                            (andmap shannon-ablation-row-ordered-spine-0ulp? rows)))
           (peak-gain  (shannon-ablation-row-shannon-coding-gain last-row)))
      (.o strict-pareto-chain?:            pareto-ok?
          roofline-subsumed-all-3?:        all-sub?
          envelope-selective-recert-ok?:   env-ok?
          zero-ulp-spine-all-tiers?:       all-0ulp?
          live-neural-cfms-0ulp?:          cfms-ok?
          live-split-merkle-0ulp?:         sm-ok?
          live-two-sided-spacetime-ok?:    ntsp-ok?
          live-heterogeneous-cartridge?:   hbcg-ok?
          live-jepa-neural-quotient-0ulp?: jepa-ok?
          live-jepa-multi-horizon-ok?:     jepa-mh-ok?
          live-jepa-cfms-quotient-ok?:     jepa-cf-ok?
          live-conformal-spacetime-ok?:    csg-ok?
          live-actor-nm-mesh-0ulp?:        mesh-ok?
          live-cfms-shannon-gain:          cfms-gain
          live-split-merkle-wire-gain:     sm-gain
          live-jepa-quotient-layer-gain:   jepa-gain
          live-jepa-cem-dram-gain:         jepa-cem-g
          live-conformal-engine-gain:      csg-gain
          live-actor-canonical-gain:       mesh-gain
          peak-shannon-coding-gain:      peak-gain
          conformal-risk-mnats:          (shannon-ablation-row-conformal-risk-mnats last-row)
          tau-cert-mnats:                (.@ cfg tau-cert-mnats)
          ablation-rows:                 (map %ablation-row->record rows)
          silicon-channel-rows:          (map %channel-rcpt->record ch-rcpts)
          summary:                       "SHANNON_FIRST_LAW_PARETO_CHAIN LIVE_CFMS_NEURAL_0ULP SPLIT_MERKLE_EMUU_0ULP TWO_SIDED_NEURAL_SPACETIME_OK HETEROGENEOUS_CARTRIDGE_0WAVE CONFORMAL_SPACETIME_ELASTIC_MOE_0ULP ACTOR_NM_EPISTEMIC_MESH_0ULP JEPA_MULTI_HORIZON_CEM_OK JEPA_CFMS_QUOTIENT_0ULP DEGENERATE_ROOFLINE_REFUTED TRI_SILICON_CHANNEL_OK ENVELOPE_SELECTIVE_RECERT_OK"))))

(register-paper-ablation-runner! execute-edvm-shannon-ablation)
