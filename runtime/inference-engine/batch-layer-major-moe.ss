;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dense/Pooled Expert-Group Execution, Live 256B Tape Capture, and Cyclic
;;; Wave-Wrap Overlapped Async Cold-Ring Lookahead helpers for `batch-layer-major`.

(import :tao3k/kontinuum/runtime/inference-engine/model-objects
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
                 current-metal-resident-ctx metal-resident-fused-ffn!
                 metal-resident-roofline-mac-floor)
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/batch-moe-row-shard
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 argmax-f32 matvec-offset-f32! matvec-offset-batch-f32!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 intent-moe-bank? intent-moe-bank-physical-slab-store
                 intent-moe-bank-exact-lossless?
                 intent-moe-bank-predicted-by-layer
                 intent-moe-bank-last-layer-eids
                 intent-moe-bank-last-layer-eids-set!
                 intent-moe-bank-auto-coact-lookahead?
                 intent-moe-observe-coactivation!
                 intent-moe-predict-next-experts)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
                 q2-eora-matrix? q2-eora-matrix-rank
                 elastic-layer-moe-tape-receipt-admitted?
                 elastic-layer-moe-tape-receipt-records-emitted)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 exact-window-slot? exact-window-slot-gate
                 exact-window-slot-up exact-window-slot-down
                 physical-expert-slab-q2-gate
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

(export
  %row-unmasked?
  %lookahead-target-layer
  %exec-dense-moe-expert-group!
  %select-masked-argmax-f32
  %emit-live-layer-tape-flat!
  %fill-group-io!
  %run-par-job!
  %exec-groups-pooled-flat!
  %collect-layer-eids-by-bank-flat
  %observe-and-launch-coact-lookahead!
  %start-next-layer-async-lookahead!
  %await-next-layer-async-lookahead!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%row-unmasked? mask) (or (not mask) (and (integer? mask) (<= mask 0))))

(def (%lookahead-target-layer (sl-s : :fixnum) (sl-e : :fixnum) (nl-phys : :fixnum) (l : :fixnum))
  (cond
    ((fx< (fx+ l 1) sl-e) (fx+ l 1))
    ((and (fx= sl-s 0) (fx>= sl-e nl-phys) (fx>= nl-phys 2) (fx= (fx+ l 1) nl-phys)) 0)
    (else #f)))

(def (%exec-dense-moe-expert-group! wg wu wd e xbs-vec gate-bs up-bs act-bs outs-vec g hdim moed act-fn (opt-cell #f) (act-k 0))
  (let ((go (fx* e moed hdim))
        (do (fx* e hdim moed)))
    (unless (metal-resident-fused-ffn! wg go wu go wd do act-k xbs-vec outs-vec g moed hdim)
      (if (##fx= g 1)
        (let ((xb (##vector-ref xbs-vec 0))
              (gb (##vector-ref gate-bs 0))
              (ub (##vector-ref up-bs   0))
              (ab (##vector-ref act-bs  0))
              (ob (##vector-ref outs-vec 0)))
          (matvec-offset-f32! wg go xb gb moed hdim)
          (matvec-offset-f32! wu go xb ub moed hdim)
          (act-fn gb ub ab moed)
          (matvec-offset-f32! wd do ab ob hdim moed))
        (begin
          (matvec-offset-batch-f32! wg go xbs-vec gate-bs g moed hdim opt-cell)
          (matvec-offset-batch-f32! wu go xbs-vec up-bs   g moed hdim opt-cell)
          (let jlp ((j 0))
            (when (##fx< j g)
              (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) moed)
              (jlp (##fx+ j 1))))
          (matvec-offset-batch-f32! wd do act-bs outs-vec g hdim moed opt-cell))))))

(def (%select-masked-argmax-f32 (logits : :f32vector) (vsz : :fixnum) mask-or-u64) => :fixnum
  (cond
    ((vocab-bitset? mask-or-u64)
     (let lp ((i 0) (best -1) (bv -inf.0))
       (if (fx>= i vsz) (if (fx>= best 0) best 0)
         (if (fx= (vocab-bitset-allows? mask-or-u64 i) 1)
           (let ((v (f32vector-ref logits i)))
             (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
               (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
           (lp (fx+ i 1) best bv)))))
    ((and (integer? mask-or-u64) (> mask-or-u64 0))
     (let lp ((i 0) (best -1) (bv -inf.0))
       (if (fx>= i (min vsz 64)) (if (fx>= best 0) best 0)
         (if (not (= (bitwise-and (arithmetic-shift mask-or-u64 (- i)) 1) 0))
           (let ((v (f32vector-ref logits i)))
             (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
               (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
           (lp (fx+ i 1) best bv)))))
    (else (let ((a (argmax-f32 logits 0 vsz))) (if (fx>= a 0) a 0)))))

(def (%emit-live-layer-tape-flat! bc l n-grps grp-ps grp-bk grp-strict grp-eid grp-cnt)
  (let ((ts (batch-context-tape-sink bc)))
    (when (vector? ts)
      (let ((ps0 #f) (bk0 #f) (gr0 #f) (eids '()) (gszs '()))
        (let glp ((g 0))
          (when (##fx< g n-grps)
            (let ((ps (##vector-ref grp-ps g)) (bk (##vector-ref grp-bk g))
                  (gr (##vector-ref grp-strict g)) (eid (##s32vector-ref grp-eid g))
                  (gsz (##s32vector-ref grp-cnt g)))
              (when (and (physical-elastic-moe-store? ps) (intent-moe-bank? bk))
                (unless ps0 (set! ps0 ps) (set! bk0 bk) (set! gr0 gr))
                (when (and (eq? ps ps0) (eq? bk bk0) (eq? gr gr0))
                  (set! eids (cons eid eids)) (set! gszs (cons gsz gszs)))))
            (glp (##fx+ g 1))))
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

(def (%fill-group-io! ms (gsz : :fixnum) xb-v gxbs gouts)
  (if (vector? ms)
    (let ((rs (##vector-ref ms 0)) (os (##vector-ref ms 1)) (off (##vector-ref ms 2)))
      (let lp ((j 0))
        (when (##fx< j gsz)
          (##vector-set! gxbs j (##vector-ref xb-v (##s32vector-ref rs (##fx+ off j))))
          (##vector-set! gouts j (##vector-ref os (##fx+ off j)))
          (lp (##fx+ j 1)))))
    (let lp ((xs ms) (j 0))
      (when (pair? xs)
        (##vector-set! gxbs j (##vector-ref xb-v (caar xs)))
        (##vector-set! gouts j (cdar xs))
        (lp (cdr xs) (##fx+ j 1))))))

(def (%run-par-job! job lw xb-v gxbs gouts gate-v up-v act-v svx hdim moed act-fn (opt-cell #f) (opt-su32 #f) (act-k 0))
  (let ((tag (##vector-ref job 0)))
    (cond
      ((eq? tag 'slab-ro)
       (let* ((ps (##vector-ref job 1)) (sl (##vector-ref job 2))
              (path (##vector-ref job 3)) (ms (##vector-ref job 4)) (gsz (##vector-ref job 5))
              (qg (physical-expert-slab-q2-gate sl))
              (rk (fxmax (physical-elastic-moe-store-eora-rank ps)
                         (if (q2-eora-matrix? qg) (q2-eora-matrix-rank qg) 0)))
              (need (fxmax rk (fx* gsz rk)))
              (vx (if (fx> need (f32vector-length svx)) (make-f32vector need 0.0) svx)))
         (%fill-group-io! ms gsz xb-v gxbs gouts)
         (physical-elastic-moe-exec-readonly-group!
           ps sl path gxbs gate-v up-v act-v gouts gsz act-fn vx
           verify-seals?: #t opt-cell: opt-cell opt-seal-u32: opt-su32)))
      ((eq? tag 'exact-pinned)
       (let ((ps (##vector-ref job 1)) (wg (##vector-ref job 2)) (wu (##vector-ref job 3))
             (wd (##vector-ref job 4)) (ms (##vector-ref job 5)) (gsz (##vector-ref job 6)))
         (%fill-group-io! ms gsz xb-v gxbs gouts)
         (physical-elastic-moe-exec-exact-weights-group!
           ps wg wu wd gxbs gate-v up-v act-v gouts gsz act-fn opt-cell)))
      (else
       (let ((eid (##vector-ref job 1)) (ms (##vector-ref job 2)) (gsz (##vector-ref job 3)))
         (%fill-group-io! ms gsz xb-v gxbs gouts)
         (%exec-dense-moe-expert-group!
           (layer-weights-moe-w-gate lw) (layer-weights-moe-w-up lw)
           (layer-weights-moe-w-down lw) eid gxbs gate-v up-v act-v gouts gsz hdim moed act-fn opt-cell act-k))))))

(def (%exec-groups-pooled-flat! bc pool eff-w l lw n-grps gb xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn ser-mc ser-su32 ser-svx (act-k 0))
  (let* ((grp-ps     (##vector-ref gb 1))  (grp-bk    (##vector-ref gb 2))
         (grp-strict (##vector-ref gb 3))  (grp-eid   (##vector-ref gb 4))
         (grp-cnt    (##vector-ref gb 5))  (grp-descs (##vector-ref gb 8))
         (par-v      (##vector-ref gb 9))  (par-jobs  (##vector-ref gb 10))
         (cold-gidx  (##vector-ref gb 11)) (cold-sl   (##vector-ref gb 12))
         (miss-idx   (##vector-ref gb 13)) (ser-gidx  (##vector-ref gb 14))
         (pin-slots  (##vector-ref gb 15))
         (n-par 0) (n-cold 0) (n-miss 0) (n-ser 0) (n-pin 0))
    (let clp ((g 0))
      (when (##fx< g n-grps)
        (let ((ps (##vector-ref grp-ps g)) (bk (##vector-ref grp-bk g))
              (strict? (##vector-ref grp-strict g)) (eid (##s32vector-ref grp-eid g))
              (gsz (##s32vector-ref grp-cnt g)) (desc (##vector-ref grp-descs g)))
          (if (physical-elastic-moe-store? ps)
            (let-values (((path sl ro?) (physical-elastic-moe-classify-group-path-fast ps bk l eid strict?)))
              (when (eq? path 'fail-closed)
                (error "physical-elastic-moe-exec-expert-batch!: fail-closed seal violation" l eid))
              (if ro?
                (let ((job (##vector-ref par-jobs n-par)))
                  (##vector-set! job 0 'slab-ro) (##vector-set! job 1 ps) (##vector-set! job 2 sl)
                  (##vector-set! job 3 path) (##vector-set! job 4 desc) (##vector-set! job 5 gsz)
                  (##vector-set! par-v n-par job) (set! n-par (##fx+ n-par 1)))
                (begin (##s32vector-set! cold-gidx n-cold g) (##vector-set! cold-sl n-cold sl)
                       (set! n-cold (##fx+ n-cold 1)))))
            (let ((job (##vector-ref par-jobs n-par)))
              (##vector-set! job 0 'dense) (##vector-set! job 1 eid)
              (##vector-set! job 2 desc) (##vector-set! job 3 gsz)
              (##vector-set! par-v n-par job) (set! n-par (##fx+ n-par 1)))))
        (clp (##fx+ g 1))))
    (try
      ;; Hit-priority pinning: pin all resident exact-window hits before victim admission.
      (let hlp ((ci 0))
        (when (##fx< ci n-cold)
          (let* ((g (##s32vector-ref cold-gidx ci)) (ps (##vector-ref grp-ps g))
                 (sl (##vector-ref cold-sl ci)) (gsz (##s32vector-ref grp-cnt g))
                 (ws (physical-elastic-moe-pin-exact-hit! ps sl gsz)))
            (if (exact-window-slot? ws)
              (let ((job (##vector-ref par-jobs n-par)))
                (##vector-set! pin-slots n-pin ws) (set! n-pin (##fx+ n-pin 1))
                (##vector-set! job 0 'exact-pinned) (##vector-set! job 1 ps)
                (##vector-set! job 2 (exact-window-slot-gate ws))
                (##vector-set! job 3 (exact-window-slot-up ws))
                (##vector-set! job 4 (exact-window-slot-down ws))
                (##vector-set! job 5 (##vector-ref grp-descs g)) (##vector-set! job 6 gsz)
                (##vector-set! par-v n-par job) (set! n-par (##fx+ n-par 1)))
              (begin (##s32vector-set! miss-idx n-miss ci) (set! n-miss (##fx+ n-miss 1)))))
          (hlp (##fx+ ci 1))))
      ;; Unpinned victim admission for cold misses.
      (let mlp ((mi 0))
        (when (##fx< mi n-miss)
          (let* ((ci (##s32vector-ref miss-idx mi)) (g (##s32vector-ref cold-gidx ci))
                 (ps (##vector-ref grp-ps g)) (eid (##s32vector-ref grp-eid g))
                 (sl (##vector-ref cold-sl ci)) (gsz (##s32vector-ref grp-cnt g))
                 (ws (or (physical-elastic-moe-pin-exact-hit! ps sl gsz)
                         (physical-elastic-moe-admit-and-pin-exact! ps sl l eid gsz))))
            (if (exact-window-slot? ws)
              (let ((job (##vector-ref par-jobs n-par)))
                (##vector-set! pin-slots n-pin ws) (set! n-pin (##fx+ n-pin 1))
                (##vector-set! job 0 'exact-pinned) (##vector-set! job 1 ps)
                (##vector-set! job 2 (exact-window-slot-gate ws))
                (##vector-set! job 3 (exact-window-slot-up ws))
                (##vector-set! job 4 (exact-window-slot-down ws))
                (##vector-set! job 5 (##vector-ref grp-descs g)) (##vector-set! job 6 gsz)
                (##vector-set! par-v n-par job) (set! n-par (##fx+ n-par 1)))
              (begin (##s32vector-set! ser-gidx n-ser g) (set! n-ser (##fx+ n-ser 1)))))
          (mlp (##fx+ mi 1))))
      (cond
        ((and (current-metal-resident-ctx) (fx> n-par 0)
              (let dlp ((i 0))
                (or (##fx>= i n-par)
                    (and (eq? (##vector-ref (##vector-ref par-v i) 0) 'dense)
                         (dlp (##fx+ i 1)))))
              (>= (* 3 moed hdim) (metal-resident-roofline-mac-floor)))
         (let slp ((i 0))
           (when (##fx< i n-par)
             (%run-par-job! (##vector-ref par-v i) lw xb-v gxbs gouts gate-v up-v act-v ser-svx hdim moed act-fn ser-mc ser-su32 act-k)
             (slp (##fx+ i 1)))))
        ((and (batch-smp-pool? pool) (fx>= eff-w 2) (fx> n-par 0) (fx< n-par eff-w))
         (batch-exec-skewed-moe-groups!
           bc pool eff-w lw par-v n-par xb-v gxbs gouts gate-v up-v act-v hdim moed act-fn ser-mc)
         (set! (batch-context-smp-parallel-waves bc) (fx+ (batch-context-smp-parallel-waves bc) 1)))
        ((and (batch-smp-pool? pool) (fx>= n-par 2))
         (batch-pool-dispatch! bc pool n-par
           (lambda (gi sc)
             (using (s sc :- batch-smp-worker-scratch)
               (%run-par-job! (##vector-ref par-v gi) lw xb-v
                              s.gxbs s.gouts s.gate-v s.up-v s.act-v s.svx hdim moed act-fn s.mv-cell s.seal-u32))))
         (set! (batch-context-smp-parallel-waves bc) (fx+ (batch-context-smp-parallel-waves bc) 1)))
        (else
         (let slp ((i 0))
           (when (##fx< i n-par)
             (%run-par-job! (##vector-ref par-v i) lw xb-v gxbs gouts gate-v up-v act-v ser-svx hdim moed act-fn ser-mc ser-su32)
             (slp (##fx+ i 1))))))
      (let tel ((i 0))
        (when (##fx< i n-par)
          (let* ((job (##vector-ref par-v i)) (tag (##vector-ref job 0)))
            (cond
              ((eq? tag 'slab-ro)
               (physical-elastic-moe-record-group-exec! (##vector-ref job 1) (##vector-ref job 3) (##vector-ref job 5)))
              ((eq? tag 'exact-pinned)
               (physical-elastic-moe-record-group-exec! (##vector-ref job 1) 'exact-fp32 (##vector-ref job 6)))))
          (tel (##fx+ i 1))))
      (let serlp ((si 0))
        (when (##fx< si n-ser)
          (let* ((g (##s32vector-ref ser-gidx si)) (gsz (##s32vector-ref grp-cnt g)))
            (%fill-group-io! (##vector-ref grp-descs g) gsz xb-v gxbs gouts)
            (physical-elastic-moe-exec-expert-batch!
              (##vector-ref grp-ps g) (##vector-ref grp-bk g) l (##s32vector-ref grp-eid g)
              gxbs gate-v up-v act-v gouts gsz act-fn (##vector-ref grp-strict g)))
          (serlp (##fx+ si 1))))
      (finally
        (let ulp ((pi 0))
          (when (##fx< pi n-pin)
            (physical-elastic-moe-unpin-exact-slot! (##vector-ref pin-slots pi))
            (##vector-set! pin-slots pi #f)
            (ulp (##fx+ pi 1))))))))

(def (%collect-layer-eids-by-bank-flat n-grps grp-bk grp-strict grp-eid)
  (let lp ((g 0) (acc '()))
    (if (##fx>= g n-grps)
      acc
      (let ((bk  (##vector-ref grp-bk g))
            (st? (and (##vector-ref grp-strict g) #t))
            (eid (##s32vector-ref grp-eid g)))
        (if (not (intent-moe-bank? bk))
          (lp (##fx+ g 1) acc)
          (let ((cell (assq bk acc)))
            (if cell
              (let ((info (cdr cell)))
                (when st?
                  (vector-set! info 0 #t)
                  (unless (memv eid (vector-ref info 1))
                    (vector-set! info 1 (cons eid (vector-ref info 1)))))
                (unless (memv eid (vector-ref info 2))
                  (vector-set! info 2 (cons eid (vector-ref info 2))))
                (lp (##fx+ g 1) acc))
              (lp (##fx+ g 1)
                  (cons (cons bk (vector st? (if st? (list eid) '()) (list eid))) acc)))))))))

(def (%observe-and-launch-coact-lookahead! l sl-s sl-e nl-phys next-l prev-by-bank curr-by-bank la-stores)
  (let ((full-wrap? (and (fx= sl-s 0) (fx>= sl-e nl-phys) (fx>= nl-phys 2))))
    (let lp ((cs curr-by-bank) (active la-stores))
      (if (null? cs)
        active
        (let* ((bk      (caar cs))
               (info    (cdar cs))
               (strict? (vector-ref info 0))
               (hetero? (and strict? (not (intent-moe-bank-exact-lossless? bk))))
               (eids    (if hetero? (vector-ref info 1) (vector-ref info 2)))
               (prev    (assq bk prev-by-bank))
               (ps      (intent-moe-bank-physical-slab-store bk)))
          (cond
            ((and prev (fx> l 0))
             (let* ((pinfo (cdr prev))
                    (peids (if hetero? (vector-ref pinfo 1) (vector-ref pinfo 2))))
               (when (and (pair? peids) (pair? eids))
                 (intent-moe-observe-coactivation! bk (fx- l 1) peids eids))))
            ((and (fx= l 0) (fx= sl-s 0) (fx>= nl-phys 2))
             (let ((tail (intent-moe-bank-last-layer-eids bk)))
               (when (and (pair? tail) (pair? eids))
                 (intent-moe-observe-coactivation! bk (fx- nl-phys 1) tail eids)))))
          (when (and full-wrap? (fx= (fx+ l 1) nl-phys) (pair? eids))
            (intent-moe-bank-last-layer-eids-set! bk eids))
          (if (and (fixnum? next-l)
                   (physical-elastic-moe-store? ps)
                   (pair? eids)
                   (intent-moe-bank-auto-coact-lookahead? bk))
            (let* ((cap   (physical-elastic-moe-store-async-stage-cap ps))
                   (preds (intent-moe-predict-next-experts bk l eids max-preds: cap))
                   (pv    (intent-moe-bank-predicted-by-layer bk)))
              (when (and (pair? preds) (vector? pv) (fx< next-l (vector-length pv)))
                (vector-set! pv next-l preds))
              (if (and (not (memq ps active))
                       (pair? preds)
                       (physical-elastic-moe-start-async-lookahead!
                         ps bk next-l preds max-admit: cap force-exact?: strict?))
                (lp (cdr cs) (cons ps active))
                (lp (cdr cs) active)))
            (lp (cdr cs) active)))))))

(def (%start-next-layer-async-lookahead! distinct-banks next-l)
  (let lp ((bs distinct-banks) (active '()))
    (if (null? bs)
      active
      (let* ((bk      (caar bs))
             (strict? (cdar bs))
             (ps      (intent-moe-bank-physical-slab-store bk))
             (pv      (intent-moe-bank-predicted-by-layer bk)))
        (if (and (physical-elastic-moe-store? ps) (vector? pv) (fx< next-l (vector-length pv)))
          (let ((hints (vector-ref pv next-l))
                (cap   (physical-elastic-moe-store-async-stage-cap ps)))
            (if (and (pair? hints)
                     (physical-elastic-moe-start-async-lookahead!
                       ps bk next-l hints max-admit: cap force-exact?: strict?))
              (lp (cdr bs) (cons ps active))
              (lp (cdr bs) active)))
          (lp (cdr bs) active))))))

(def (%await-next-layer-async-lookahead! active-stores)
  (for-each
    (lambda (ps) (physical-elastic-moe-await-async-lookahead! ps))
    active-stores))
