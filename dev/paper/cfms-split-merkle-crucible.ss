;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Live Neural CFMS Batch & Split-Merkle EMUU-KV Cut Migration Crucible
;;; (`dev/paper/cfms-split-merkle-crucible.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/compositional-serving)

(export run-live-neural-cfms-and-split-merkle-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%prefill-tokens! m seq (start-pos : :fixnum) toks) => :fixnum
  (let lp ((xs toks) (p start-pos))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) 0 #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (run-live-neural-cfms-and-split-merkle-crucible cfg mq-cfg hsrc hdst)
  (let* ((nl (.@ cfg hybrid-layers)) (hdim (.@ cfg hybrid-hidden-dim))
         (vsz (.@ cfg hybrid-vocab-size)) (tpb (.@ cfg hybrid-block-toks))
         (mk-hyb (lambda ()
                   (model-create-hybrid-ssm
                     nl hdim (.@ cfg hybrid-heads) (.@ cfg hybrid-kv-heads) 1
                     (.@ cfg hybrid-ssm-heads) (.@ cfg hybrid-ssm-k-dim)
                     (.@ cfg hybrid-ssm-v-dim) (.@ cfg hybrid-conv-kernel)
                     (.@ cfg hybrid-schedule) (.@ cfg hybrid-experts) (.@ cfg hybrid-top-k)
                     (.@ cfg hybrid-ffn-dim) (.@ cfg hybrid-expert-dim) vsz tpb 20261230)))
         (m-ref (mk-hyb)) (m-edvm (mk-hyb))
         (_clust (let ((lm-r (model-prop m-ref 'lm-head)) (lm-e (model-prop m-edvm 'lm-head)))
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
         (hot-ids (let lp ((i 0) (acc '())) (if (fx>= i 16) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (vq-idx  (vocab-quotient-build-index (model-prop m-edvm 'lm-head) vsz hdim hot-ids 16 (fx* hdim 4)))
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
    (let* ((sr-l0 (emmu-seq-fork s-ref)) (sr-vq (emmu-seq-fork s-ref)) (sr-mask (emmu-seq-fork s-ref))
           (se-vq (edvm-seq-fork-with-manifold s-src)) (se-mask (edvm-seq-fork-with-manifold s-src))
           (full-lm (fx* vsz hdim 4)) (gmask #b11111100))
      (let-values (((ref-l0 _ll0 _fl0) (forward-row-step! m-ref sr-l0 p0-ref 41 0 #f 0 nl #f))
                   ((ref-vq _lvq _fvq) (forward-row-step! m-ref sr-vq p0-ref 45 0 #f 0 nl #f))
                   ((ref-mk _lmk _fmk) (forward-row-step! m-ref sr-mask p0-ref 53 gmask #f 0 nl #f)))
        (let* ((id-l0    (make-cfms-row-identity 901 1 1 0 41 0 #f))
               (id-stale (make-cfms-row-identity 901 1 0 0 41 0 #f))
               (id-vq    (make-cfms-row-identity 901 1 1 0 45 0 #f))
               (id-mask  (make-cfms-row-identity 901 1 1 0 53 gmask #f))
               (l0-tbl   (list (make-cfms-l0-entry id-stale 999) (make-cfms-l0-entry id-l0 ref-l0)))
               (mk-thunk (lambda (sq tok msk)
                           (lambda (want-lg?)
                             (let ((b0 (model-prop m-edvm 'vq-dram-bytes-read 0)))
                               (let-values (((tk lg _fnv) (forward-row-step! m-edvm sq p0-src tok msk want-lg? 0 nl #f)))
                                 (let ((b1 (model-prop m-edvm 'vq-dram-bytes-read 0)))
                                   (values tk lg (fxmax 64 (- b1 b0)) 512)))))))
               (rows     (list
                           (make-cfms-batch-row 'ag-l0 id-l0 (mk-thunk se-vq 41 0) nl full-lm 2048)
                           (make-cfms-batch-row 'ag-vq-a id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                           (make-cfms-batch-row 'ag-vq-b id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                           (make-cfms-batch-row 'ag-vq-c id-vq (mk-thunk se-vq 45 0) nl full-lm 2048)
                           (make-cfms-batch-row 'ag-mask id-mask (mk-thunk se-mask 53 gmask) nl full-lm 2048)))
               (dma-pool  (linear-dma-pool-create 4))
               (cfms-rcpt (cfms-serve-neural-batch! rows l0-tbl dma-pool mq-cfg hsrc hdst (.@ cfg total-hydration-us)))
               (toks      (map cfms-row-outcome-token (cfms-batch-receipt-outcomes cfms-rcpt)))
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
          (let ((pool (emuu-canonical-pool-create)) (buf0 (make-u8vector bbytes 0)))
            (let ilp ((bi 0))
              (when (fx< bi (emmu-seq-block-count s-src))
                (emmu-slab-read-bytes! ar-src (emmu-seq-block-at s-src bi) buf0 0 bbytes)
                (emuu-canonical-pool-intern! pool 1 1 (fx* bi tpb) buf0)
                (ilp (fx+ bi 1))))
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
              (model-destroy! m-ref) (model-destroy! m-edvm)
              (values cfms-ok? sm-ok?
                      (cfms-batch-receipt-shannon-coding-gain cfms-rcpt)
                      (emuu-split-merkle-cut-packet-shannon-wire-gain pkt)))))))))
