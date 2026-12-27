;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Layer-Major Expert-Grouped Batch Execution, Full-Wave Parallel Attention/SSM,
;;; MoE, Shared-FFN, Epilogue, and LM-Head, Live 256B Tri-Backend Tape Capture,
;;; and Cyclic Wave-Wrap Overlapped Async Cold-Ring Lookahead
;;; (`runtime/inference-engine/batch-layer-major.ss`, composing `./batch-smp-pool.ss`).
;;;
;;; Zero C/FFI imports, zero raw mutexes, `final: #t` typed records.

(import :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-index?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! matvec-f32! matvec-offset-f32! softmax-f32!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 seq-edvm-manifold edvm-seq-manifold-moe-residency-bank
                 edvm-manifold-observe-moe-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 intent-moe-bank? intent-moe-bank-physical-slab-store
                 intent-moe-bank-predicted-by-layer
                 intent-moe-bank-last-layer-eids
                 intent-moe-bank-last-layer-eids-set!
                 intent-moe-bank-auto-coact-lookahead?
                 intent-moe-observe-coactivation!
                 intent-moe-predict-next-experts
                 intent-moe-coexist-prewave-sync! intent-moe-route-adaptive!
                 intent-moe-unpin-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
                 elastic-layer-moe-tape-receipt-admitted?
                 elastic-layer-moe-tape-receipt-records-emitted)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 exact-window-slot? exact-window-slot-gate
                 exact-window-slot-up exact-window-slot-down
                 physical-elastic-moe-store? physical-elastic-moe-store-eora-rank
                 physical-elastic-moe-store-async-stage-cap
                 physical-elastic-moe-classify-group-path-fast
                 physical-elastic-moe-pin-exact-hit!
                 physical-elastic-moe-admit-and-pin-exact!
                 physical-elastic-moe-unpin-exact-slot!
                 physical-elastic-moe-exec-exact-weights-group!
                 physical-elastic-moe-exec-readonly-group!
                 physical-elastic-moe-record-group-exec!
                 physical-elastic-moe-exec-expert-batch!
                 physical-elastic-moe-pack-layer-tape-256b!
                 physical-elastic-moe-start-async-lookahead!
                 physical-elastic-moe-await-async-lookahead!))

(export (struct-out batch-row)
        (struct-out batch-context)
        (struct-out decode-context)
        (struct-out batch-smp-pool)
        (struct-out batch-wave-scratch)
        batch-smp-pool-destroy!
        batch-smp-scratch-reuse-hits
        exec-layer-major-batch!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Dense MoE Group Kernel, Live 256B Tape & Cyclic Wave-Wrap Lookahead ──────

(def (%row-unmasked? mask) (or (not mask) (and (integer? mask) (<= mask 0))))

(def (%lookahead-target-layer (sl-s : :fixnum) (sl-e : :fixnum) (nl-phys : :fixnum) (l : :fixnum))
  (cond
    ((fx< (fx+ l 1) sl-e) (fx+ l 1))
    ((and (fx= sl-s 0) (fx>= sl-e nl-phys) (fx>= nl-phys 2) (fx= (fx+ l 1) nl-phys)) 0)
    (else #f)))

(def (%exec-dense-moe-expert-group! wg wu wd e xbs-vec gate-bs up-bs act-bs outs-vec g hdim moed act-fn)
  (let ((go (fx* e moed hdim))
        (do (fx* e hdim moed)))
    (let jlp ((j 0))
      (when (##fx< j g)
        (let ((xb (##vector-ref xbs-vec j))
              (gb (##vector-ref gate-bs j))
              (ub (##vector-ref up-bs   j))
              (ab (##vector-ref act-bs  j))
              (ob (##vector-ref outs-vec j)))
          (matvec-offset-f32! wg go xb gb moed hdim)
          (matvec-offset-f32! wu go xb ub moed hdim)
          (act-fn gb ub ab moed)
          (matvec-offset-f32! wd do ab ob hdim moed))
        (jlp (##fx+ j 1))))))

(def (%emit-live-layer-tape! bc l ordered-groups)
  (let ((ts (batch-context-tape-sink bc)))
    (when (vector? ts)
      (let ((ps0 #f) (bk0 #f) (gr0 #f) (eids '()) (gszs '()))
        (for-each
          (lambda (g)
            (let ((ps (car g)) (bk (cadr g)) (gr (caddr g)) (eid (cadddr g)) (gsz (length (car (cddddr g)))))
              (when (and (physical-elastic-moe-store? ps) (intent-moe-bank? bk))
                (unless ps0 (set! ps0 ps) (set! bk0 bk) (set! gr0 gr))
                (when (and (eq? ps ps0) (eq? bk bk0) (eq? gr gr0))
                  (set! eids (cons eid eids)) (set! gszs (cons gsz gszs))))))
          ordered-groups)
        (when (and ps0 (pair? eids))
          (let* ((cur (vector-ref ts 2)) (mrec (vector-ref ts 3))
                 (rem (fxmax 0 (fx- mrec cur)))
                 (rc  (physical-elastic-moe-pack-layer-tape-256b!
                        ps0 bk0 l (reverse eids) (vector-ref ts 0) gr0 (vector-ref ts 1) cur rem
                        (vector-ref ts 4) (vector-ref ts 5) (vector-ref ts 6) (vector-ref ts 7)
                        (vector-ref ts 8) (vector-ref ts 9) (vector-ref ts 10)
                        group-sizes: (reverse gszs))))
            (when (elastic-layer-moe-tape-receipt-admitted? rc)
              (vector-set! ts 2 (fx+ cur (elastic-layer-moe-tape-receipt-records-emitted rc))))
            (set! (batch-context-tape-receipts bc) (cons rc (batch-context-tape-receipts bc)))))))))

(def (%fill-group-io! ms xb-v gxbs gouts)
  (let lp ((xs ms) (j 0))
    (when (pair? xs)
      (vector-set! gxbs j (vector-ref xb-v (caar xs)))
      (vector-set! gouts j (cdar xs))
      (lp (cdr xs) (fx+ j 1)))))

(def (%run-par-job! job lw xb-v gxbs gouts gate-v up-v act-v svx hdim moed act-fn)
  (let ((tag (vector-ref job 0)))
    (cond
      ((eq? tag 'slab-ro)
       (let* ((ps (vector-ref job 1)) (sl (vector-ref job 2))
              (path (vector-ref job 3)) (ms (vector-ref job 4)) (gsz (vector-ref job 5))
              (rk (physical-elastic-moe-store-eora-rank ps))
              (need (fxmax rk (fx* gsz rk)))
              (vx (if (fx> need (f32vector-length svx)) (make-f32vector need 0.0) svx)))
         (%fill-group-io! ms xb-v gxbs gouts)
         (physical-elastic-moe-exec-readonly-group!
           ps sl path gxbs gate-v up-v act-v gouts gsz act-fn vx verify-seals?: #t)))
      ((eq? tag 'exact-pinned)
       (let ((ps (vector-ref job 1)) (wg (vector-ref job 2)) (wu (vector-ref job 3))
             (wd (vector-ref job 4)) (ms (vector-ref job 5)) (gsz (vector-ref job 6)))
         (%fill-group-io! ms xb-v gxbs gouts)
         (physical-elastic-moe-exec-exact-weights-group!
           ps wg wu wd gxbs gate-v up-v act-v gouts gsz act-fn)))
      (else
       (let ((eid (vector-ref job 1)) (ms (vector-ref job 2)) (gsz (vector-ref job 3)))
         (%fill-group-io! ms xb-v gxbs gouts)
         (%exec-dense-moe-expert-group!
           (layer-weights-moe-w-gate lw) (layer-weights-moe-w-up lw)
           (layer-weights-moe-w-down lw) eid gxbs gate-v up-v act-v gouts gsz hdim moed act-fn))))))

(def (%exec-groups-pooled! bc pool l lw ordered-groups xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn)
  (let ((par-l '()) (cold-l '()) (ser-l '()) (pinned-slots '()))
    (for-each
      (lambda (g)
        (let* ((ps (car g)) (bk (cadr g)) (gram? (caddr g)) (eid (cadddr g))
               (members (reverse (car (cddddr g)))) (gsz (length members)))
          (if (physical-elastic-moe-store? ps)
            (let-values (((path sl ro?) (physical-elastic-moe-classify-group-path-fast ps bk l eid gram?)))
              (when (eq? path 'fail-closed)
                (error "physical-elastic-moe-exec-expert-batch!: fail-closed seal violation" l eid))
              (if ro?
                (set! par-l (cons (vector 'slab-ro ps sl path members gsz) par-l))
                (set! cold-l (cons (vector ps bk gram? eid sl members gsz) cold-l))))
            (set! par-l (cons (vector 'dense eid members gsz) par-l)))))
      ordered-groups)
    (try
      ;; Hit-priority pinning: pin all resident exact-window hits first so no
      ;; same-layer cold miss can evict a resident hit within the same layer.
      (let ((miss-l '()))
        (for-each
          (lambda (cg)
            (let* ((ps (vector-ref cg 0)) (sl (vector-ref cg 4))
                   (ms (vector-ref cg 5)) (gsz (vector-ref cg 6))
                   (ws (physical-elastic-moe-pin-exact-hit! ps sl gsz)))
              (if (exact-window-slot? ws)
                (begin
                  (set! pinned-slots (cons ws pinned-slots))
                  (set! par-l (cons (vector 'exact-pinned ps
                                            (exact-window-slot-gate ws) (exact-window-slot-up ws)
                                            (exact-window-slot-down ws) ms gsz)
                                    par-l)))
                (set! miss-l (cons cg miss-l)))))
          (reverse cold-l))
        ;; Unpinned victim admission: admit cold misses into unpinned slots so
        ;; they execute concurrently across all SMP workers.
        (for-each
          (lambda (cg)
            (let* ((ps (vector-ref cg 0)) (bk (vector-ref cg 1)) (gram? (vector-ref cg 2))
                   (eid (vector-ref cg 3)) (sl (vector-ref cg 4))
                   (ms (vector-ref cg 5)) (gsz (vector-ref cg 6))
                   (ws (or (physical-elastic-moe-pin-exact-hit! ps sl gsz)
                           (physical-elastic-moe-admit-and-pin-exact! ps sl l eid gsz))))
              (if (exact-window-slot? ws)
                (begin
                  (set! pinned-slots (cons ws pinned-slots))
                  (set! par-l (cons (vector 'exact-pinned ps
                                            (exact-window-slot-gate ws) (exact-window-slot-up ws)
                                            (exact-window-slot-down ws) ms gsz)
                                    par-l)))
                (set! ser-l (cons (vector ps bk gram? eid ms gsz) ser-l)))))
          (reverse miss-l)))
      (let* ((par-v (list->vector (reverse par-l)))
             (n-par (vector-length par-v)))
        (if (and (batch-smp-pool? pool) (fx>= n-par 2))
          (begin
            (batch-pool-dispatch! bc pool n-par
              (lambda (gi sc)
                (using (s sc :- batch-smp-worker-scratch)
                  (%run-par-job! (vector-ref par-v gi) lw xb-v
                                 s.gxbs s.gouts s.gate-v s.up-v s.act-v s.svx hdim moed act-fn))))
            (set! (batch-context-smp-parallel-waves bc) (fx+ (batch-context-smp-parallel-waves bc) 1)))
          (let ((s-svx (make-f32vector 16 0.0)))
            (let slp ((i 0))
              (when (fx< i n-par)
                (%run-par-job! (vector-ref par-v i) lw xb-v gxbs gouts gate-v up-v act-v s-svx hdim moed act-fn)
                (slp (fx+ i 1))))))
        (let tel ((i 0))
          (when (fx< i n-par)
            (let* ((job (vector-ref par-v i)) (tag (vector-ref job 0)))
              (cond
                ((eq? tag 'slab-ro)
                 (physical-elastic-moe-record-group-exec! (vector-ref job 1) (vector-ref job 3) (vector-ref job 5)))
                ((eq? tag 'exact-pinned)
                 (physical-elastic-moe-record-group-exec! (vector-ref job 1) 'exact-fp32 (vector-ref job 6)))))
            (tel (fx+ i 1))))
        (for-each
          (lambda (sj)
            (%fill-group-io! (vector-ref sj 4) xb-v gxbs gouts)
            (physical-elastic-moe-exec-expert-batch!
              (vector-ref sj 0) (vector-ref sj 1) l (vector-ref sj 3) gxbs gate-v up-v act-v gouts
              (vector-ref sj 5) act-fn (vector-ref sj 2)))
          (reverse ser-l)))
      (finally
        (for-each physical-elastic-moe-unpin-exact-slot! pinned-slots)))))

(def (%collect-layer-eids-by-bank ordered-groups)
  (let lp ((gs ordered-groups) (acc '()))
    (if (null? gs)
      acc
      (let* ((g (car gs)) (bk (cadr g)) (eid (cadddr g)))
        (if (not (intent-moe-bank? bk))
          (lp (cdr gs) acc)
          (let ((cell (assq bk acc)))
            (if cell
              (begin (unless (memv eid (cdr cell)) (set-cdr! cell (cons eid (cdr cell))))
                     (lp (cdr gs) acc))
              (lp (cdr gs) (cons (cons bk (list eid)) acc)))))))))

(def (%observe-and-launch-coact-lookahead! l sl-s sl-e nl-phys next-l prev-by-bank curr-by-bank la-stores)
  (let ((full-wrap? (and (fx= sl-s 0) (fx>= sl-e nl-phys) (fx>= nl-phys 2))))
    (let lp ((cs curr-by-bank) (active la-stores))
      (if (null? cs)
        active
        (let* ((bk   (caar cs))
               (eids (cdar cs))
               (prev (assq bk prev-by-bank))
               (ps   (intent-moe-bank-physical-slab-store bk)))
          (cond
            ((and prev (fx> l 0))
             (intent-moe-observe-coactivation! bk (fx- l 1) (cdr prev) eids))
            ((and (fx= l 0) (fx= sl-s 0) (fx>= nl-phys 2))
             (let ((tail (intent-moe-bank-last-layer-eids bk)))
               (when (pair? tail)
                 (intent-moe-observe-coactivation! bk (fx- nl-phys 1) tail eids)))))
          (when (and full-wrap? (fx= (fx+ l 1) nl-phys))
            (intent-moe-bank-last-layer-eids-set! bk eids))
          (if (and (fixnum? next-l)
                   (physical-elastic-moe-store? ps)
                   (not (memq ps active))
                   (intent-moe-bank-auto-coact-lookahead? bk))
            (let* ((cap   (physical-elastic-moe-store-async-stage-cap ps))
                   (preds (intent-moe-predict-next-experts bk l eids max-preds: cap)))
              (if (and (pair? preds)
                       (physical-elastic-moe-start-async-lookahead! ps bk next-l preds max-admit: cap))
                (lp (cdr cs) (cons ps active))
                (lp (cdr cs) active)))
            (lp (cdr cs) active)))))))

(def (%start-next-layer-async-lookahead! distinct-banks next-l)
  (let lp ((bs distinct-banks) (active '()))
    (if (null? bs)
      active
      (let* ((bk (car bs))
             (ps (intent-moe-bank-physical-slab-store bk))
             (pv (intent-moe-bank-predicted-by-layer bk)))
        (if (and (physical-elastic-moe-store? ps) (vector? pv) (fx< next-l (vector-length pv)))
          (let ((hints (vector-ref pv next-l))
                (cap   (physical-elastic-moe-store-async-stage-cap ps)))
            (if (and (pair? hints)
                     (physical-elastic-moe-start-async-lookahead! ps bk next-l hints max-admit: cap))
              (lp (cdr bs) (cons ps active))
              (lp (cdr bs) active)))
          (lp (cdr bs) active))))))

(def (%await-next-layer-async-lookahead! active-stores)
  (for-each
    (lambda (ps) (physical-elastic-moe-await-async-lookahead! ps))
    active-stores))

;; ── Full-Wave Layer-Major Expert-Grouped Batch Execution (0-ULP Parity) ──────

(def (exec-layer-major-batch! model bc rows pend m row-wl? sl-s sl-e nl-phys res lrows lfnv on-row-logits)
  (let* ((hdim   (model-hidden-dim model))
         (nexp   (model-n-routed-experts model))
         (topk   (model-n-experts-per-tok model))
         (moed   (model-prop model 'moe-ffn-dim 0))
         (shd    (model-prop model 'shared-ffn-dim 0))
         (sig?   (fx= (model-moe-routing-kind model) 1))
         (lvec   (model-prop model 'layers))
         (act-fn (forward-row-ffn-act-fn model))
         (hrows  (batch-context-hidden-rows bc))
         (p-idxs (list->vector pend))
         (cfg-w  (batch-context-smp-workers bc))
         (eff-w  (if (fx> cfg-w 0) cfg-w (if (fx>= hdim 128) 4 1)))
         (pool   (batch-ensure-smp-pool! bc eff-w m hdim moed shd))
         (wsc    (batch-ensure-wave-scratch! bc m hdim nexp moed topk))
         (ser-sc (batch-wave-scratch-serial-row-sc wsc))
         (xb-v   (batch-wave-scratch-xb-v wsc))
         (xb2-v  (batch-wave-scratch-xb2-v wsc))
         (rlog-v (batch-wave-scratch-rlog-v wsc))
         (rscr-v (batch-wave-scratch-rscr-v wsc))
         (gate-v (batch-wave-scratch-gate-v wsc))
         (up-v   (batch-wave-scratch-up-v wsc))
         (act-v  (batch-wave-scratch-act-v wsc))
         (gxbs   (batch-wave-scratch-gxbs wsc))
         (gouts  (batch-wave-scratch-gouts wsc))
         (row-chosen (batch-wave-scratch-row-chosen wsc))
         (row-wsum   (batch-wave-scratch-row-wsum wsc))
         (row-pinned (batch-wave-scratch-row-pinned wsc))
         (row-banks  (batch-wave-scratch-row-banks wsc))
         (row-eouts  (batch-wave-scratch-row-eouts wsc))
         (row-eout-bufs (batch-wave-scratch-row-eout-bufs wsc))
         (distinct-banks '()) (syncs 0) (wrap-la-stores '()))
    ;; Prewave coexistence sync once per distinct `intent-moe-bank` across the whole wave.
    (let slp ((p 0))
      (when (fx< p m)
        (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
               (mf  (seq-edvm-manifold (batch-row-seq r)))
               (bk  (and mf (edvm-seq-manifold-moe-residency-bank mf))))
          (when (and (intent-moe-bank? bk) (not (memq bk distinct-banks)))
            (intent-moe-coexist-prewave-sync! bk)
            (set! distinct-banks (cons bk distinct-banks))
            (set! syncs (fx+ syncs 1))))
        (slp (fx+ p 1))))
    (set! distinct-banks (reverse distinct-banks))
    (set! (batch-context-layer-major-waves bc) (fx+ (batch-context-layer-major-waves bc) 1))
    (set! (batch-context-prewave-syncs bc) (fx+ (batch-context-prewave-syncs bc) syncs))
    ;; Embedding lookup once when slice starts at layer 0.
    (when (fx= sl-s 0)
      (let elp ((p 0))
        (when (fx< p m)
          (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
            (forward-row-embed! model (batch-row-tok r) (vector-ref hrows idx)))
          (elp (fx+ p 1)))))
    ;; Wave-scoped try/finally guarantees wave-wrap (`L-1 -> Layer 0`) lookahead
    ;; overlaps Final RMSNorm + LM-Head and always commits quiescently before return.
    (try
      (let ((prev-by-bank '()))
        (let llp ((l sl-s))
          (when (fx< l sl-e)
            (let* ((lw         (vector-ref lvec l))
                   (next-l     (and (fx> nexp 0) (%lookahead-target-layer sl-s sl-e nl-phys l)))
                   (wrap-step? (and (fixnum? next-l) (fx= next-l 0) (fx> l 0)))
                   (la-stores  (if (fixnum? next-l)
                                 (%start-next-layer-async-lookahead! distinct-banks next-l)
                                 '())))
              (try
                ;; Attention/SSM + Post-Attn Residual + FFN RMSNorm in parallel across disjoint sequences.
                (batch-pool-dispatch! bc pool m
                  (lambda (p sc)
                    (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
                           (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                      (forward-row-layer-attn-and-ffn-norm!
                        model l l (batch-row-seq r) (batch-row-pos r)
                        (vector-ref hrows idx) (vector-ref xb-v p) (vector-ref xb2-v p) #f rsc))))
                ;; Zero FFN outputs and run Dense FFN or Expert-Grouped Multi-Row MoE + Shared FFN.
                (let zlp ((p 0))
                  (when (fx< p m)
                    (let ((ob (vector-ref xb2-v p)))
                      (let clp ((k 0)) (when (##fx< k hdim) (##f32vector-set! ob k 0.0) (clp (##fx+ k 1)))))
                    (zlp (fx+ p 1))))
                (if (fx<= nexp 0)
                  (batch-pool-dispatch! bc pool m
                    (lambda (p sc)
                      (let ((rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                        (forward-row-exec-dense-ffn! model lw (vector-ref xb-v p) (vector-ref xb2-v p) rsc))))
                  (let ((rbias  (layer-weights-moe-router-bias lw))
                        (groups '()))
                    ;; Deterministic main-thread routing & bank pinning across rows.
                    (let rlp ((p 0))
                      (when (fx< p m)
                        (let* ((idx     (vector-ref p-idxs p))
                               (r       (vector-ref rows idx))
                               (seq     (batch-row-seq r))
                               (gram?   (not (%row-unmasked? (batch-row-mask r))))
                               (xb      (vector-ref xb-v p))
                               (rlogits (vector-ref rlog-v p))
                               (rscores (vector-ref rscr-v p))
                               (mf      (seq-edvm-manifold seq))
                               (bk      (and mf (edvm-seq-manifold-moe-residency-bank mf)))
                               (ps      (and (intent-moe-bank? bk) (intent-moe-bank-physical-slab-store bk))))
                          (vector-set! row-banks p bk)
                          (matvec-f32! (layer-weights-moe-router lw) xb rlogits nexp hdim)
                          (if sig?
                            (let sl ((e 0))
                              (when (fx< e nexp)
                                (f32vector-set! rscores e (fl+ (forward-row-sigmoid-f64 (f32vector-ref rlogits e))
                                                               (if rbias (f32vector-ref rbias e) 0.0)))
                                (sl (fx+ e 1))))
                            (softmax-f32! rlogits 0 rscores 0 nexp))
                          (let-values (((chosen pinned)
                                        (if (intent-moe-bank? bk)
                                          (intent-moe-route-adaptive! bk l rscores nexp topk gram?)
                                          (values
                                            (let kl ((k 0) (picked '()))
                                              (if (fx>= k topk) (reverse picked)
                                                (let fb ((e 0) (bi -1) (bv -inf.0))
                                                  (if (fx>= e nexp) (kl (fx+ k 1) (cons bi picked))
                                                    (let ((sc (f32vector-ref rscores e)))
                                                      (if (and (not (memv e picked)) (or (fx< bi 0) (fl> sc bv)))
                                                        (fb (fx+ e 1) e sc) (fb (fx+ e 1) bi bv)))))))
                                            '()))))
                            (when mf (edvm-manifold-observe-moe-experts! mf l chosen))
                            (let* ((eb (vector-ref row-eout-bufs p))
                                   (ws (let sl ((es chosen) (s 0.0))
                                         (if (null? es) (if (fl> s 0.0) s 1.0)
                                           (sl (cdr es) (fl+ s (f32vector-ref rscores (car es))))))))
                              (vector-set! row-chosen p chosen)
                              (f64vector-set! row-wsum p ws)
                              (vector-set! row-pinned p pinned)
                              (vector-set! row-eouts p eb)
                              (let gl ((es chosen) (ki 0))
                                (when (pair? es)
                                  (let* ((eid (car es))
                                         (ob  (if (and (vector? eb) (fx< ki (vector-length eb)))
                                                (vector-ref eb ki)
                                                (make-f32vector hdim 0.0))))
                                    (let find-g ((gs groups))
                                      (if (null? gs)
                                        (set! groups (cons (list ps bk gram? eid (list (cons p ob))) groups))
                                        (let ((g (car gs)))
                                          (if (and (eq? (car g) ps) (eq? (cadr g) bk)
                                                   (eq? (caddr g) gram?) (fx= (cadddr g) eid))
                                            (set-car! (cddddr g) (cons (cons p ob) (car (cddddr g))))
                                            (find-g (cdr gs))))))
                                    (gl (cdr es) (fx+ ki 1))))))))
                        (rlp (fx+ p 1))))
                    (try
                      (let* ((ordered-groups (reverse groups))
                             (curr-by-bank   (%collect-layer-eids-by-bank ordered-groups)))
                        (set! la-stores
                              (%observe-and-launch-coact-lookahead!
                                l sl-s sl-e nl-phys next-l prev-by-bank curr-by-bank la-stores))
                        (set! prev-by-bank curr-by-bank)
                        (%emit-live-layer-tape! bc l ordered-groups)
                        (%exec-groups-pooled!
                          bc pool l lw ordered-groups xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn))
                      ;; Accumulate expert outputs per row in EXACT `chosen` order (0-ULP parity).
                      (let alp ((p 0))
                        (when (fx< p m)
                          (let ((chosen  (vector-ref row-chosen p))
                                (rscores (vector-ref rscr-v p))
                                (ws      (f64vector-ref row-wsum p))
                                (eo      (vector-ref row-eouts p))
                                (out-b   (vector-ref xb2-v p)))
                            (let kl ((es chosen) (ki 0))
                              (when (pair? es)
                                (let ((wt (fl/ (f32vector-ref rscores (car es)) ws)))
                                  (axpy-f32! wt (vector-ref eo ki) 0 out-b 0 hdim))
                                (kl (cdr es) (fx+ ki 1)))))
                          (alp (fx+ p 1))))
                      ;; Optional shared expert executed in parallel across disjoint rows.
                      (when (and (> shd 0) (layer-weights-moe-sh-gate lw))
                        (let ((wsg (layer-weights-moe-sh-gate lw))
                              (wsu (layer-weights-moe-sh-up lw))
                              (wsd (layer-weights-moe-sh-down lw)))
                          (batch-pool-dispatch! bc pool m
                            (lambda (p sc)
                              (let ((sg (if sc (batch-smp-worker-scratch-sh-g sc) (make-f32vector shd 0.0)))
                                    (su (if sc (batch-smp-worker-scratch-sh-u sc) (make-f32vector shd 0.0)))
                                    (sa (if sc (batch-smp-worker-scratch-sh-a sc) (make-f32vector shd 0.0)))
                                    (so (if sc (batch-smp-worker-scratch-sh-o sc) (make-f32vector hdim 0.0)))
                                    (xb (vector-ref xb-v p)))
                                (matvec-f32! wsg xb sg shd hdim)
                                (matvec-f32! wsu xb su shd hdim)
                                (act-fn sg su sa shd)
                                (matvec-f32! wsd sa so hdim shd)
                                (axpy-f32! 1.0 so 0 (vector-ref xb2-v p) 0 hdim))))))
                      (finally
                        (let ulp ((p 0))
                          (when (fx< p m)
                            (let ((bk (vector-ref row-banks p))
                                  (pn (vector-ref row-pinned p)))
                              (when (and (intent-moe-bank? bk) (not (null? pn)))
                                (intent-moe-unpin-experts! bk l pn)))
                            (ulp (fx+ p 1))))))))
                ;; Plasticity cone epilogue + Post-FFN norm + Residual add in parallel across disjoint rows.
                (batch-pool-dispatch! bc pool m
                  (lambda (p _sc)
                    (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
                      (forward-row-layer-ffn-epilogue!
                        model l (batch-row-seq r) (vector-ref xb-v p) (vector-ref xb2-v p) (vector-ref hrows idx)))))
                (finally
                  (when (pair? la-stores)
                    (if wrap-step?
                      (set! wrap-la-stores la-stores)
                      (%await-next-layer-async-lookahead! la-stores))))))
            (llp (fx+ l 1)))))
      ;; Finalize norm + LM-Head in parallel while wave-wrap Layer-0 cold I/O overlaps.
      (when (fx>= sl-e nl-phys)
        (let ((par-lm? (not (vocab-quotient-index? (model-prop model 'vocab-quotient-index #f)))))
          (if par-lm?
            (batch-pool-dispatch! bc pool m
              (lambda (p sc)
                (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
                       (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                  (let-values (((nt logits fnv)
                                (forward-row-finalize-logits!
                                  model (vector-ref hrows idx) (vector-ref xb-v p)
                                  (batch-row-mask r) (vector-ref row-wl? idx) rsc)))
                    (s32vector-set! res idx nt)
                    (vector-set! lrows idx logits)
                    (u64vector-set! lfnv idx fnv)))))
            (let flp ((p 0))
              (when (fx< p m)
                (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
                  (let-values (((nt logits fnv)
                                (forward-row-finalize-logits!
                                  model (vector-ref hrows idx) (vector-ref xb-v p)
                                  (batch-row-mask r) (vector-ref row-wl? idx) ser-sc)))
                    (s32vector-set! res idx nt)
                    (vector-set! lrows idx logits)
                    (u64vector-set! lfnv idx fnv)))
                (flp (fx+ p 1)))))
          (when (procedure? on-row-logits)
            (let clp ((p 0))
              (when (fx< p m)
                (let ((idx (vector-ref p-idxs p)))
                  (on-row-logits idx (vector-ref lrows idx) (u64vector-ref lfnv idx)))
                (clp (fx+ p 1)))))))
      (finally
        (when (pair? wrap-la-stores)
          (%await-next-layer-async-lookahead! wrap-la-stores))))))
