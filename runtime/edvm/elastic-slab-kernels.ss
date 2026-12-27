;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Tri-Backend (Metal/CUDA/Ascend) 256B Indirect MoE Dispatch Planner and
;;; Atomic Coalesced Multi-Expert Layer Superwave Tape Packer (< 400 LOC,
;;; composing `./elastic-slab-batch-kernels.ss`, zero C/FFI, zero hotpath alloc).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        "./elastic-slab-batch-kernels.ss")

(export
  (import: "./elastic-slab-batch-kernels.ss")
  (struct-out elastic-gpu-dispatch-plan)
  (struct-out elastic-layer-moe-tape-receipt)
  elastic-slab-backend-tile-width
  elastic-slab-plan-gpu-dispatch
  elastic-slab-pack-gpu-dispatch-256b!
  elastic-slab-pack-layer-moe-tape-256b!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct elastic-gpu-dispatch-plan
  ((backend : :symbol) (admitted? : :boolean) (dtype-code : :fixnum)
   (eora-epilogue? : :boolean) (dispatch-count : :fixnum)
   (block-x : :fixnum) (grid-x : :fixnum) (grid-y : :fixnum)
   (rows : :fixnum) (cols : :fixnum) (eora-rank : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-gpu-dispatch-plan)

(def (elastic-slab-backend-tile-width (backend : :symbol)) => :fixnum
  (if (eq? backend 'ascend) 16 32))

(def (elastic-slab-plan-gpu-dispatch (backend : :symbol) (tier : :symbol)
                                     (rows : :fixnum) (cols : :fixnum) (eora-rank : :fixnum)
                                     (exact-lossless? : :boolean) (grammar-constrained? : :boolean)
                                     (seal-valid? : :boolean)
                                     group-size: (group-size 1)) => elastic-gpu-dispatch-plan
  (let* ((bx (elastic-slab-backend-tile-width backend))
         (gx (if (fx> rows 0) (fxquotient (fx+ rows (fx- bx 1)) bx) 0)))
    (cond
      ((or (not seal-valid?) (fx<= group-size 0))
       (make-elastic-gpu-dispatch-plan backend #f 0 #f 0 bx 0 0 rows cols 0))
      ((or exact-lossless? grammar-constrained?)
       (make-elastic-gpu-dispatch-plan backend #t 0 #f 1 bx gx group-size rows cols 0))
      ((and (eq? tier 'q2-eora) (fx> eora-rank 0))
       (make-elastic-gpu-dispatch-plan backend #t 1 #t 2 bx gx group-size rows cols eora-rank))
      ((or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
       (make-elastic-gpu-dispatch-plan backend #t 1 #f 1 bx gx group-size rows cols 0))
      (else
       (make-elastic-gpu-dispatch-plan backend #t 0 #f 1 bx gx group-size rows cols 0)))))

;; Pack 0, 1, or 2 blind 256B GPU dispatch records into `tape` starting at `rec-idx`.
(def (elastic-slab-pack-gpu-dispatch-256b! (plan : elastic-gpu-dispatch-plan)
                                           (tape : :u8vector) (rec-idx : :fixnum)
                                           (pso-main : :fixnum) (pso-eora : :fixnum)
                                           (buf-weights : :fixnum) (buf-x : :fixnum)
                                           (buf-out : :fixnum) (buf-eora-u : :fixnum)
                                           (buf-eora-v : :fixnum)
                                           layer: (layer-id 0) eid: (expert-id 0)) => :fixnum
  (using (p plan :- elastic-gpu-dispatch-plan)
    (if (or (not p.admitted?) (fx<= p.grid-y 0))
      0
      (begin
        (pack-gpu-dispatch-256b!
          tape rec-idx 1 pso-main
          p.grid-x p.grid-y 1 p.block-x 1 1
          (list (list 0 buf-weights) (list 1 buf-x) (list 2 buf-out))
          (list (list 3 p.rows) (list 4 p.cols) (list 5 p.dtype-code)
                (list 6 p.eora-rank) (list 7 layer-id) (list 8 expert-id) (list 9 p.grid-y)))
        (if p.eora-epilogue?
          (begin
            (pack-gpu-dispatch-256b!
              tape (fx+ rec-idx 1) 1 pso-eora
              p.grid-x p.grid-y 1 p.block-x 1 1
              (list (list 0 buf-eora-u) (list 1 buf-eora-v) (list 2 buf-x) (list 3 buf-out))
              (list (list 4 p.rows) (list 5 p.cols) (list 6 p.eora-rank)
                    (list 7 p.dtype-code) (list 8 layer-id) (list 9 expert-id) (list 10 p.grid-y)))
            2)
          1)))))

;; Atomic Coalesced Multi-Expert Layer Superwave 256B Tape Receipt & Packer.
(defstruct elastic-layer-moe-tape-receipt
  ((admitted? : :boolean) (backend : :symbol) (layer : :fixnum) (k-eff : :fixnum)
   (records-emitted : :fixnum) (eora-epilogues : :fixnum)
   (exact-dispatches : :fixnum) (lowbit-dispatches : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-layer-moe-tape-receipt)

(def (elastic-slab-pack-layer-moe-tape-256b!
       (backend : :symbol) (layer : :fixnum) (chosen-eids : :list) (plans : :list)
       (tape : :u8vector) (base-rec-idx : :fixnum) (max-records : :fixnum)
       (pso-main : :fixnum) (pso-eora : :fixnum)
       (buf-weights-fn : :procedure) (buf-x : :fixnum) (buf-out : :fixnum)
       (buf-eora-u-fn : :procedure) (buf-eora-v-fn : :procedure)) => elastic-layer-moe-tape-receipt
  (let* ((k-eff (length chosen-eids)) (tape-cap (fxquotient (u8vector-length tape) 256)))
    (let preflight ((ps plans) (tot 0) (ok? (fx= k-eff (length plans))))
      (if (null? ps)
        (if (or (not ok?) (fx< base-rec-idx 0) (fx> tot max-records) (fx> (fx+ base-rec-idx tot) tape-cap))
          (make-elastic-layer-moe-tape-receipt #f backend layer k-eff 0 0 0 0)
          (let emit ((es chosen-eids) (ps2 plans) (cur base-rec-idx) (emitted 0) (eora-n 0) (exact-n 0) (low-n 0))
            (if (null? es)
              (make-elastic-layer-moe-tape-receipt #t backend layer k-eff emitted eora-n exact-n low-n)
              (let* ((eid  (car es)) (p (car ps2))
                     (nrec (elastic-slab-pack-gpu-dispatch-256b!
                             p tape cur pso-main pso-eora (buf-weights-fn eid) buf-x buf-out
                             (buf-eora-u-fn eid) (buf-eora-v-fn eid) layer: layer eid: eid))
                     (low? (fx= (elastic-gpu-dispatch-plan-dtype-code p) 1))
                     (eo?  (elastic-gpu-dispatch-plan-eora-epilogue? p)))
                (emit (cdr es) (cdr ps2) (fx+ cur nrec) (fx+ emitted nrec)
                      (if eo? (fx+ eora-n 1) eora-n) (if low? exact-n (fx+ exact-n 1))
                      (if low? (fx+ low-n 1) low-n))))))
        (let ((p (car ps)))
          (preflight (cdr ps) (fx+ tot (elastic-gpu-dispatch-plan-dispatch-count p))
                     (and ok? (elastic-gpu-dispatch-plan-admitted? p)
                          (fx> (elastic-gpu-dispatch-plan-grid-y p) 0))))))))
