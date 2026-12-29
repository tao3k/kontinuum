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

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u32-le u8-ref-f32-le)
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
                 current-metal-resident-ctx metal-resident-fused-ffn!
                 metal-resident-record-firewall-skip! metal-resident-roofline-mac-floor)
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-superblocks
                 metal-resident-post-attn-dense-chain! metal-resident-final-lm-head!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-whole-model
                 metal-resident-exec-whole-model-1cb!)
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        :tao3k/kontinuum/runtime/inference-engine/batch-gqa-attention
        :tao3k/kontinuum/runtime/inference-engine/batch-moe-row-shard
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-index?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! argmax-f32 rmsnorm-f32! rmsnorm-f32/cell! matvec-f32! matvec-offset-f32!
                 matvec-batch-f32! matvec-offset-batch-f32! softmax-f32!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 seq-edvm-manifold edvm-seq-manifold-moe-residency-bank
                 edvm-seq-manifold-force-exact-precision?
                 edvm-manifold-observe-moe-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 intent-moe-bank? intent-moe-bank-physical-slab-store
                 intent-moe-bank-exact-lossless?
                 intent-moe-bank-predicted-by-layer
                 intent-moe-bank-last-layer-eids
                 intent-moe-bank-last-layer-eids-set!
                 intent-moe-bank-auto-coact-lookahead?
                 intent-moe-observe-coactivation!
                 intent-moe-predict-next-experts
                 intent-moe-coexist-prewave-sync! intent-moe-route-adaptive!
                 intent-moe-unpin-experts!)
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
  ;; Returns alist `((bank . #(strict? strict-eids all-eids)) ...)` isolating
  ;; escalated-row experts from elastic-row experts during heterogeneous waves.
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
              ;; Refresh per-layer hints with live exact-row co-activation predictions so
              ;; start-of-layer lookahead overlaps attention with exact target experts!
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

;; ── Full-Wave Layer-Major Expert-Grouped Batch Execution (0-ULP Parity) ──────

(def (exec-layer-major-batch! model bc rows pend m row-wl? sl-s sl-e nl-phys res lrows lfnv on-row-logits
                              (row-eval? #f) (same-seq? #f))
  (let* ((hdim   (model-hidden-dim model))
         (nexp   (model-n-routed-experts model))
         (topk   (model-n-experts-per-tok model))
         (moed   (model-prop model 'moe-ffn-dim 0))
         (shd    (model-prop model 'shared-ffn-dim 0))
         (ffnd   (if (fx> nexp 0) shd (model-prop model 'ffn-dim 0)))
         (vsz    (model-vocab-size model))
         (sig?   (fx= (model-moe-routing-kind model) 1))
         (lvec   (model-prop model 'layers))
         (nh-m   (model-prop model 'n-heads 1))
         (nkv-m  (model-prop model 'n-kv-heads 1))
         (hd-m   (model-head-dim model))
         (max-q  (let qlp ((l sl-s) (mq (fx* nh-m hd-m)))
                   (if (fx>= l sl-e) mq
                     (let ((wq (layer-weights-wq (vector-ref lvec l))))
                       (qlp (fx+ l 1) (if (and (f32vector? wq) (fx> hdim 0))
                                        (fxmax mq (fxquotient (f32vector-length wq) hdim)) mq))))))
         (max-kv (let klp ((l sl-s) (mk (fx* nkv-m hd-m)))
                   (if (fx>= l sl-e) mk
                     (let ((wk (layer-weights-wk (vector-ref lvec l))))
                       (klp (fx+ l 1) (if (and (f32vector? wk) (fx> hdim 0))
                                        (fxmax mk (fxquotient (f32vector-length wk) hdim)) mk))))))
         (act-fn (forward-row-ffn-act-fn model))
         (act-k  (model-ffn-act-kind model))
         (hrows  (batch-context-hidden-rows bc))
         (cfg-w  (batch-context-smp-workers bc))
         (eff-w  (if (fx> cfg-w 0) cfg-w (if (fx>= hdim 128) 4 1)))
         (pool   (batch-ensure-smp-pool! bc eff-w m hdim moed shd))
         (wsc    (batch-ensure-wave-scratch! bc m hdim nexp moed topk ffnd vsz max-q max-kv))
         (gb     (batch-wave-scratch-grp-buf wsc))
         (p-idxs (let ((pv (##vector-ref gb 0)))
                   (let plp ((xs pend) (i 0))
                     (if (null? xs) pv
                       (begin (##vector-set! pv i (car xs)) (plp (cdr xs) (##fx+ i 1)))))))
         (cap-m  (batch-wave-scratch-cap-m wsc))
         (ser-sc (batch-wave-scratch-serial-row-sc wsc))
         (ser-mc (batch-wave-scratch-serial-mv-cell wsc))
         (xb-v   (batch-wave-scratch-xb-v wsc))
         (xb2-v  (batch-wave-scratch-xb2-v wsc))
         (rlog-v (batch-wave-scratch-rlog-v wsc))
         (rscr-v (batch-wave-scratch-rscr-v wsc))
         (gate-v (batch-wave-scratch-gate-v wsc))
         (up-v   (batch-wave-scratch-up-v wsc))
         (act-v  (batch-wave-scratch-act-v wsc))
         (gxbs   (batch-wave-scratch-gxbs wsc))
         (gouts  (batch-wave-scratch-gouts wsc))
         (ff-gv  (batch-wave-scratch-ff-gate-v wsc))
         (ff-uv  (batch-wave-scratch-ff-up-v wsc))
         (ff-av  (batch-wave-scratch-ff-act-v wsc))
         (ff-ov  (batch-wave-scratch-ff-out-v wsc))
         (lm-lv  (batch-wave-scratch-lm-logits-v wsc))
         (lm-ov  (batch-wave-scratch-lm-outs-v wsc))
         (row-chosen (batch-wave-scratch-row-chosen wsc))
         (row-wsum   (batch-wave-scratch-row-wsum wsc))
         (row-pinned (batch-wave-scratch-row-pinned wsc))
         (row-banks  (batch-wave-scratch-row-banks wsc))
         (row-eouts  (batch-wave-scratch-row-eouts wsc))
         (row-eout-bufs (batch-wave-scratch-row-eout-bufs wsc))
         (distinct-banks '()) (syncs 0) (wrap-la-stores '()) (any-exact? #f)
         (any-edvm? (batch-any-edvm-manifold? rows p-idxs m))
         (h-v (let ((v (make-vector m #f)))
                (let hlp ((p 0))
                  (when (##fx< p m)
                    (##vector-set! v p (##vector-ref hrows (##vector-ref p-idxs p)))
                    (hlp (##fx+ p 1))))
                v))
         (h-res-box (box #f))
         (pre-qkv-done? #f)
         (final-lm-done? #f)
         (chain-ev-lo #f)
         (chain-ev-epi #f)
         (q-v  (batch-wave-scratch-q-v wsc))
         (k-v  (batch-wave-scratch-k-v wsc))
         (v-v  (batch-wave-scratch-v-v wsc))
         (ao-v (batch-wave-scratch-attn-o-v wsc)))
    ;; Prewave coexistence sync once per distinct `intent-moe-bank` across the whole wave,
    ;; tracking per-bank `any-row-force-exact?` for heterogeneous async Exact-Window lookahead.
    (let slp ((p 0))
      (when (fx< p m)
        (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
               (mf  (seq-edvm-manifold (batch-row-seq r)))
               (fx? (and mf (edvm-seq-manifold-force-exact-precision? mf)))
               (st? (or (not (%row-unmasked? (batch-row-mask r))) fx?))
               (bk  (and mf (edvm-seq-manifold-moe-residency-bank mf))))
          (when fx? (set! any-exact? #t))
          (when (intent-moe-bank? bk)
            (let ((cell (assq bk distinct-banks)))
              (if cell
                (when st? (set-cdr! cell #t))
                (begin
                  (intent-moe-coexist-prewave-sync! bk)
                  (set! distinct-banks (cons (cons bk st?) distinct-banks))
                  (set! syncs (fx+ syncs 1)))))))
        (slp (fx+ p 1))))
    (when (and any-exact? (current-metal-resident-ctx))
      (metal-resident-record-firewall-skip!))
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
    ;; Precision firewall: force FP64 CPU execution if any row escalated exact precision.
    (parameterize ((current-metal-resident-ctx (if any-exact? #f (current-metal-resident-ctx))))
     (let* ((par-lm-ok? (not (vocab-quotient-index? (model-prop model 'vocab-quotient-index #f))))
            (lm-head-w  (model-prop model 'lm-head #f))
            (rms-fin-w  (model-prop model 'rms-final #f))
            (fcap-w     (model-final-logit-softcap model))
            (all-eval?  (and (fx>= sl-e nl-phys)
                             (let el ((p 0))
                               (or (fx>= p m)
                                   (and (or (not row-eval?) (vector-ref row-eval? (vector-ref p-idxs p)))
                                        (el (fx+ p 1)))))))
            (can-term-lm? (and all-eval? par-lm-ok? (f32vector? lm-head-w) (f32vector? rms-fin-w) (fx> vsz 0))))
      (try
       (let-values (((wm-ran? wm-lm-done? wm-ev-lo wm-ev-epi)
                     (metal-resident-exec-whole-model-1cb!
                       model rows p-idxs m sl-s sl-e nl-phys h-v max-q max-kv
                       any-edvm? row-eval? row-wl? lm-lv ser-sc)))
        (when wm-lm-done?
          (set! final-lm-done? #t)
          (when (vector? wm-ev-lo) (set! chain-ev-lo wm-ev-lo))
          (when (u8vector? wm-ev-epi) (set! chain-ev-epi wm-ev-epi)))
        (unless wm-ran?
       ;; Ensure any deferred GPU-resident KV is flushed to `emmu-slab-arena` before CPU/SBF/FP64 execution.
       (let flp ((p 0))
         (when (fx< p m)
           (emmu-seq-ensure-host-kv-synced! (batch-row-seq (vector-ref rows (vector-ref p-idxs p))))
           (flp (fx+ p 1))))
       (let ((prev-by-bank '()))
         (let llp ((l sl-s))
           (when (fx< l sl-e)
             (let* ((lw         (vector-ref lvec l))
                    (next-l     (and (fx> nexp 0) (%lookahead-target-layer sl-s sl-e nl-phys l)))
                    (wrap-step? (and (fixnum? next-l) (fx= next-l 0) (fx> l 0)))
                    (la-stores  (if (fixnum? next-l)
                                  (%start-next-layer-async-lookahead! distinct-banks next-l)
                                  '()))
                    (dense-chain?
                      (and (current-metal-resident-ctx)
                           (not any-edvm?)
                           (fx<= nexp 0) (fx> ffnd 0)
                           (batch-layer-gqa-eligible? model lw m)
                           (f32vector? (layer-weights-w-gate lw))
                           (f32vector? (layer-weights-w-up lw))
                           (f32vector? (layer-weights-w-down lw)))))
               (try
                 ;; Weight-shared batched GQA/SSM (or causal/parallel fallback) + Post-Attn Residual + FFN RMSNorm.
                 (batch-exec-layer-attn-and-ffn-norm!
                   model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc
                   same-seq? h-v pre-qkv-done? dense-chain? h-res-box)
                 (set! pre-qkv-done? #f)
                 (let ((chain-ok?
                         (and dense-chain?
                              (let* ((wq-l   (layer-weights-wq lw))
                                     (qdim-l (if (fx> hdim 0) (fxquotient (f32vector-length wq-l) hdim) (fx* nh-m hd-m)))
                                     (next-chain?
                                       (and (fx< (fx+ l 1) sl-e)
                                            (batch-layer-gqa-eligible? model (vector-ref lvec (fx+ l 1)) m)))
                                     (term-chain?
                                       (and (not next-chain?) (fx= (fx+ l 1) sl-e) can-term-lm?))
                                     (tail-kind (cond (next-chain? 'next-qkv) (term-chain? 'final-lm) (else 'none)))
                                     (tail-args
                                       (cond
                                         (next-chain?
                                          (let* ((lw2  (vector-ref lvec (fx+ l 1)))
                                                 (wq2  (layer-weights-wq lw2)) (wk2 (layer-weights-wk lw2))
                                                 (wv2  (layer-weights-wv lw2))
                                                 (kev2 (or (not (fx= (model-attention-k-eq-v model) 0)) (not (f32vector? wv2))))
                                                 (qd2  (if (fx> hdim 0) (fxquotient (f32vector-length wq2) hdim) (fx* nh-m hd-m)))
                                                 (kvd2 (if (fx> hdim 0) (fxquotient (f32vector-length wk2) hdim) (fx* nkv-m hd-m))))
                                            (vector (layer-weights-rms-att lw2) wq2 wk2 wv2 kev2 q-v k-v v-v qd2 kvd2)))
                                         (term-chain?
                                          (let ((lo (make-vector m #f)))
                                            (let flp ((p 0))
                                              (when (fx< p m)
                                                (let ((idx (vector-ref p-idxs p)))
                                                  (vector-set! lo p (if (vector-ref row-wl? idx) (make-f32vector vsz 0.0) (vector-ref lm-lv p))))
                                                (flp (fx+ p 1))))
                                            (set! chain-ev-lo lo)
                                            (vector rms-fin-w lm-head-w fcap-w lo vsz)))
                                         (else #f))))
                                (and (metal-resident-post-attn-dense-chain!
                                       (layer-weights-wo lw) (layer-weights-post-attn-norm lw)
                                       (layer-weights-rms-ffn lw)
                                       (layer-weights-w-gate lw) (layer-weights-w-up lw) (layer-weights-w-down lw)
                                       act-k (layer-weights-post-ffn-norm lw)
                                       ao-v h-v m hdim qdim-l ffnd (unbox h-res-box) tail-kind tail-args)
                                     (begin
                                       (set-box! h-res-box #t)
                                       (when next-chain? (set! pre-qkv-done? #t))
                                       (when term-chain? (set! final-lm-done? #t))
                                       #t))))))
                  (unless chain-ok?
                    (when dense-chain?
                      ;; Roofline skip fallback: execute deferred Post-Attn `WO` + Norm + Residual + FFN RMSNorm.
                      (set-box! h-res-box #f)
                      (let* ((wq-l (layer-weights-wq lw))
                             (qdim-l (if (fx> hdim 0) (fxquotient (f32vector-length wq-l) hdim) (fx* nh-m hd-m)))
                             (panorm (layer-weights-post-attn-norm lw))
                             (rms-f  (layer-weights-rms-ffn lw)))
                        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-wo lw) 0 ao-v xb2-v m hdim qdim-l ser-mc)
                        (batch-pool-dispatch! bc pool m
                          (lambda (p _sc)
                            (let ((x (vector-ref hrows (vector-ref p-idxs p)))
                                  (xb (vector-ref xb-v p)) (xb2 (vector-ref xb2-v p)))
                              (when panorm (rmsnorm-f32! xb2 0 panorm 0 xb2 0 hdim 1e-5))
                              (axpy-f32! 1.0 xb2 0 x 0 hdim)
                              (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5))))))
                    ;; Zero FFN outputs and run Dense FFN or Expert-Grouped Multi-Row MoE + Shared FFN.
                (let zlp ((p 0))
                  (when (fx< p m)
                    (let ((ob (vector-ref xb2-v p)))
                      (let clp ((k 0)) (when (##fx< k hdim) (##f32vector-set! ob k 0.0) (clp (##fx+ k 1)))))
                    (zlp (fx+ p 1))))
                (if (fx<= nexp 0)
                  (if (and (fx>= m 1) (fx> ffnd 0) (f32vector? (layer-weights-w-gate lw))
                           (f32vector? (layer-weights-w-up lw)) (f32vector? (layer-weights-w-down lw)))
                    (unless (metal-resident-fused-ffn!
                              (layer-weights-w-gate lw) 0 (layer-weights-w-up lw) 0
                              (layer-weights-w-down lw) 0 act-k xb-v xb2-v m ffnd hdim)
                      (batch-dispatch-fused-gate-up!
                        bc pool eff-w (layer-weights-w-gate lw) (layer-weights-w-up lw) xb-v ff-gv ff-uv m ffnd hdim ser-mc)
                      (batch-pool-dispatch! bc pool m
                        (lambda (p _sc)
                          (act-fn (vector-ref ff-gv p) (vector-ref ff-uv p) (vector-ref ff-av p) ffnd)))
                      (batch-dispatch-row-block-matvec!
                        bc pool eff-w (layer-weights-w-down lw) 0 ff-av xb2-v m hdim ffnd ser-mc))
                    (batch-pool-dispatch! bc pool m
                      (lambda (p sc)
                        (let ((rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                          (forward-row-exec-dense-ffn! model lw (vector-ref xb-v p) (vector-ref xb2-v p) rsc)))))
                  (let ((rbias      (layer-weights-moe-router-bias lw))
                        (grp-ps     (##vector-ref gb 1))
                        (grp-bk     (##vector-ref gb 2))
                        (grp-strict (##vector-ref gb 3))
                        (grp-eid    (##vector-ref gb 4))
                        (grp-cnt    (##vector-ref gb 5))
                        (grp-rows   (##vector-ref gb 6))
                        (grp-outs   (##vector-ref gb 7))
                        (n-grps     0))
                    ;; Weight-shared MoE router projection across all `m >= 1` rows (`eff-w`-core when `nexp >= 32`).
                    (batch-dispatch-row-block-matvec!
                      bc pool eff-w (layer-weights-moe-router lw) 0 xb-v rlog-v m nexp hdim ser-mc)
                    ;; Deterministic main-thread routing & flat zero-GC grouping across rows.
                    (let rlp ((p 0))
                      (when (fx< p m)
                        (let* ((idx     (vector-ref p-idxs p))
                               (r       (vector-ref rows idx))
                               (seq     (batch-row-seq r))
                               (rlogits (vector-ref rlog-v p))
                               (rscores (vector-ref rscr-v p))
                               (mf      (seq-edvm-manifold seq))
                               (strict? (or (not (%row-unmasked? (batch-row-mask r)))
                                            (and mf (edvm-seq-manifold-force-exact-precision? mf))))
                               (bk      (and mf (edvm-seq-manifold-moe-residency-bank mf)))
                               (ps      (and (intent-moe-bank? bk) (intent-moe-bank-physical-slab-store bk))))
                          (vector-set! row-banks p bk)
                          (if sig?
                            (let sl ((e 0))
                              (when (fx< e nexp)
                                (f32vector-set! rscores e (fl+ (forward-row-sigmoid-f64 (f32vector-ref rlogits e))
                                                               (if rbias (f32vector-ref rbias e) 0.0)))
                                (sl (fx+ e 1))))
                            (softmax-f32! rlogits 0 rscores 0 nexp))
                          (let-values (((chosen pinned)
                                        (if (intent-moe-bank? bk)
                                          (intent-moe-route-adaptive! bk l rscores nexp topk strict?)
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
                                    (let find-g ((g 0))
                                      (if (##fx>= g n-grps)
                                        (let ((off (##fx* n-grps cap-m)))
                                          (##vector-set! grp-ps n-grps ps)
                                          (##vector-set! grp-bk n-grps bk)
                                          (##vector-set! grp-strict n-grps strict?)
                                          (##s32vector-set! grp-eid n-grps eid)
                                          (##s32vector-set! grp-cnt n-grps 1)
                                          (##s32vector-set! grp-rows off p)
                                          (##vector-set! grp-outs off ob)
                                          (set! n-grps (##fx+ n-grps 1)))
                                        (if (and (eq? (##vector-ref grp-ps g) ps)
                                                 (eq? (##vector-ref grp-bk g) bk)
                                                 (eq? (##vector-ref grp-strict g) strict?)
                                                 (##fx= (##s32vector-ref grp-eid g) eid))
                                          (let* ((j (##s32vector-ref grp-cnt g))
                                                 (off (##fx+ (##fx* g cap-m) j)))
                                            (##s32vector-set! grp-rows off p)
                                            (##vector-set! grp-outs off ob)
                                            (##s32vector-set! grp-cnt g (##fx+ j 1)))
                                          (find-g (##fx+ g 1)))))
                                    (gl (cdr es) (fx+ ki 1))))))))
                        (rlp (fx+ p 1))))
                    (try
                      (let ((curr-by-bank (%collect-layer-eids-by-bank-flat n-grps grp-bk grp-strict grp-eid)))
                        (set! la-stores
                              (%observe-and-launch-coact-lookahead!
                                l sl-s sl-e nl-phys next-l prev-by-bank curr-by-bank la-stores))
                        (set! prev-by-bank curr-by-bank)
                        (%emit-live-layer-tape-flat! bc l n-grps grp-ps grp-bk grp-strict grp-eid grp-cnt)
                        (%exec-groups-pooled-flat!
                          bc pool eff-w l lw n-grps gb xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn
                          ser-mc (batch-wave-scratch-serial-seal-u32 wsc) (batch-wave-scratch-serial-svx wsc) act-k))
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
                      ;; Optional shared expert via 1-CB fused Metal FFN or SMP row-block sharing.
                      (when (and (> shd 0) (layer-weights-moe-sh-gate lw))
                        (let ((wsg (layer-weights-moe-sh-gate lw))
                              (wsu (layer-weights-moe-sh-up lw))
                              (wsd (layer-weights-moe-sh-down lw)))
                          (if (metal-resident-fused-ffn! wsg 0 wsu 0 wsd 0 act-k xb-v ff-ov m shd hdim)
                            (batch-pool-dispatch! bc pool m
                              (lambda (p _sc)
                                (axpy-f32! 1.0 (vector-ref ff-ov p) 0 (vector-ref xb2-v p) 0 hdim)))
                            (if (fx>= m 1)
                              (begin
                                (batch-dispatch-fused-gate-up! bc pool eff-w wsg wsu xb-v ff-gv ff-uv m shd hdim ser-mc)
                                (batch-pool-dispatch! bc pool m
                                  (lambda (p _sc)
                                    (act-fn (vector-ref ff-gv p) (vector-ref ff-uv p) (vector-ref ff-av p) shd)))
                                (batch-dispatch-row-block-matvec! bc pool eff-w wsd 0 ff-av ff-ov m hdim shd ser-mc)
                                (batch-pool-dispatch! bc pool m
                                  (lambda (p _sc)
                                    (axpy-f32! 1.0 (vector-ref ff-ov p) 0 (vector-ref xb2-v p) 0 hdim))))
                              (let ((sg (vector-ref ff-gv 0)) (su (vector-ref ff-uv 0))
                                    (sa (vector-ref ff-av 0)) (so (vector-ref ff-ov 0))
                                    (xb (vector-ref xb-v 0)))
                                (matvec-f32! wsg xb sg shd hdim)
                                (matvec-f32! wsu xb su shd hdim)
                                (act-fn sg su sa shd)
                                (matvec-f32! wsd sa so hdim shd)
                                (axpy-f32! 1.0 so 0 (vector-ref xb2-v 0) 0 hdim))))))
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
                (set-box! h-res-box #f)))
                (finally
                  (when (pair? la-stores)
                    (if wrap-step?
                      (set! wrap-la-stores la-stores)
                      (%await-next-layer-async-lookahead! la-stores))))))
            (llp (fx+ l 1)))))))
      ;; Finalize norm + Selective LM-Head (`SLM-1`) + Zero-Wave Top-2 Margin Entropy (`ZWE-1`)
      ;; strictly on rows requesting logits/argmax while wave-wrap Layer-0 cold I/O overlaps.
      (when (fx>= sl-e nl-phys)
        (let* ((ent-v   (batch-context-step-entropy-mbits bc))
               (eval-ps (let elp ((p 0) (acc '()))
                          (if (fx>= p m)
                            (list->vector (reverse acc))
                            (let ((idx (vector-ref p-idxs p)))
                              (if (or (not row-eval?) (vector-ref row-eval? idx))
                                (elp (fx+ p 1) (cons p acc))
                                (begin
                                  (s32vector-set! res idx 0)
                                  (vector-set! lrows idx #f)
                                  (u64vector-set! lfnv idx 0)
                                  (when (and (s32vector? ent-v) (fx< idx (s32vector-length ent-v)))
                                    (s32vector-set! ent-v idx -1))
                                  (elp (fx+ p 1) acc)))))))
               (n-eval  (vector-length eval-ps))
               (n-skip  (fx- m n-eval)))
          (when (fx> n-skip 0)
            (set! (batch-context-lm-head-skips bc)
              (fx+ (batch-context-lm-head-skips bc) n-skip)))
          (when (fx> n-eval 0)
            (let ((par-lm? (not (vocab-quotient-index? (model-prop model 'vocab-quotient-index #f))))
                  (lm-head (model-prop model 'lm-head #f))
                  (rms-fin (model-prop model 'rms-final #f))
                  (fcap    (model-final-logit-softcap model)))
              (if (and final-lm-done? (u8vector? chain-ev-epi))
                (let elp ((ep 0))
                  (when (fx< ep n-eval)
                    (let* ((p    (vector-ref eval-ps ep))
                           (idx  (vector-ref p-idxs p))
                           (off  (fx* ep 16))
                           (nt   (u8-ref-u32-le chain-ev-epi off))
                           (b1   (u8-ref-f32-le chain-ev-epi (fx+ off 4)))
                           (b2   (u8-ref-f32-le chain-ev-epi (fx+ off 8)))
                           (has2 (u8-ref-u32-le chain-ev-epi (fx+ off 12)))
                           (emb  (if (fx> has2 0) (margin->entropy-mbits (fl- b1 b2)) 0)))
                      (s32vector-set! res idx nt)
                      (vector-set! lrows idx #f)
                      (u64vector-set! lfnv idx 0)
                      (when (and (s32vector? ent-v) (fx< idx (s32vector-length ent-v)))
                        (s32vector-set! ent-v idx emb)))
                    (elp (fx+ ep 1))))
              (if (and par-lm? (fx>= n-eval 1) (f32vector? lm-head) (f32vector? rms-fin) (fx> vsz 0))
                (let* ((ev-lo (if (and final-lm-done? (vector? chain-ev-lo))
                                chain-ev-lo
                                (let ((lo (make-vector n-eval #f)))
                                  (let flp ((ep 0))
                                    (when (fx< ep n-eval)
                                      (let* ((p (vector-ref eval-ps ep)) (idx (vector-ref p-idxs p)))
                                        (vector-set! lo ep (if (vector-ref row-wl? idx) (make-f32vector vsz 0.0) (vector-ref lm-lv p))))
                                      (flp (fx+ ep 1))))
                                  lo)))
                       (gpu-lm?
                         (or final-lm-done?
                             (let ((ev-h (make-vector n-eval #f)))
                               (let hlp ((ep 0))
                                 (when (fx< ep n-eval)
                                   (vector-set! ev-h ep (vector-ref hrows (vector-ref p-idxs (vector-ref eval-ps ep))))
                                   (hlp (fx+ ep 1))))
                               (metal-resident-final-lm-head!
                                 rms-fin lm-head fcap ev-h ev-lo n-eval vsz hdim
                                 (and (fx= n-eval m) (unbox h-res-box)))))))
                  (unless gpu-lm?
                    (let ((ev-xb (make-vector n-eval #f)))
                      (batch-pool-dispatch! bc pool n-eval
                        (lambda (ep sc)
                          (let* ((p    (vector-ref eval-ps ep))
                                 (idx  (vector-ref p-idxs p))
                                 (xbp  (vector-ref xb-v p))
                                 (cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
                            (rmsnorm-f32/cell! (vector-ref hrows idx) 0 rms-fin 0 xbp 0 hdim 1e-5 cell)
                            (vector-set! ev-xb ep xbp))))
                      (batch-dispatch-row-block-matvec! bc pool eff-w lm-head 0 ev-xb ev-lo n-eval vsz hdim ser-mc)))
                  (batch-pool-dispatch! bc pool n-eval
                    (lambda (ep _sc)
                      (let* ((p      (vector-ref eval-ps ep))
                             (idx    (vector-ref p-idxs p))
                             (r      (vector-ref rows idx))
                             (logits (vector-ref ev-lo ep))
                             (wl?    (vector-ref row-wl? idx)))
                        (when (and (not gpu-lm?) (fl> fcap 0.0))
                          (let clp ((i 0))
                            (when (fx< i vsz)
                              (f32vector-set! logits i (forward-softcap-f64 (f32vector-ref logits i) fcap))
                              (clp (fx+ i 1)))))
                        (let ((fnv (fnv64-f32vector logits vsz)))
                          (let-values (((nt ent-mb)
                                        (batch-logits-argmax-and-entropy-mbits logits vsz (batch-row-mask r))))
                            (s32vector-set! res idx nt)
                            (vector-set! lrows idx (if wl? logits #f))
                            (u64vector-set! lfnv idx fnv)
                            (when (and (s32vector? ent-v) (fx< idx (s32vector-length ent-v)))
                              (s32vector-set! ent-v idx ent-mb))))))))
                (if par-lm?
                  (batch-pool-dispatch! bc pool n-eval
                    (lambda (ep sc)
                      (let* ((p   (vector-ref eval-ps ep))
                             (idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
                             (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                        (let-values (((nt logits fnv)
                                      (forward-row-finalize-logits!
                                        model (vector-ref hrows idx) (vector-ref xb-v p)
                                        (batch-row-mask r) (vector-ref row-wl? idx) rsc)))
                          (s32vector-set! res idx nt)
                          (vector-set! lrows idx logits)
                          (u64vector-set! lfnv idx fnv)
                          (when (and (s32vector? ent-v) (fx< idx (s32vector-length ent-v)))
                            (let ((lg (or logits (and (forward-row-scratch? rsc) (forward-row-scratch-logits rsc)))))
                              (if (and (f32vector? lg) (fx>= (f32vector-length lg) vsz))
                                (let-values (((_t em) (batch-logits-argmax-and-entropy-mbits lg vsz (batch-row-mask r))))
                                  (s32vector-set! ent-v idx em))
                                (s32vector-set! ent-v idx -1))))))))
                  (let flp ((ep 0))
                    (when (fx< ep n-eval)
                      (let* ((p   (vector-ref eval-ps ep))
                             (idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
                        (let-values (((nt logits fnv)
                                      (forward-row-finalize-logits!
                                        model (vector-ref hrows idx) (vector-ref xb-v p)
                                        (batch-row-mask r) (vector-ref row-wl? idx) ser-sc)))
                          (s32vector-set! res idx nt)
                          (vector-set! lrows idx logits)
                          (u64vector-set! lfnv idx fnv)
                          (when (and (s32vector? ent-v) (fx< idx (s32vector-length ent-v)))
                            (let ((lg (or logits (and (forward-row-scratch? ser-sc) (forward-row-scratch-logits ser-sc)))))
                              (if (and (f32vector? lg) (fx>= (f32vector-length lg) vsz))
                                (let-values (((_t em) (batch-logits-argmax-and-entropy-mbits lg vsz (batch-row-mask r))))
                                  (s32vector-set! ent-v idx em))
                                (s32vector-set! ent-v idx -1))))))
                      (flp (fx+ ep 1))))))))
            (when (procedure? on-row-logits)
              (let clp ((ep 0))
                (when (fx< ep n-eval)
                  (let ((idx (vector-ref p-idxs (vector-ref eval-ps ep))))
                    (on-row-logits idx (vector-ref lrows idx) (u64vector-ref lfnv idx)))
                  (clp (fx+ ep 1))))))))
      (finally
        (when (pair? wrap-la-stores)
          (%await-next-layer-async-lookahead! wrap-la-stores))))))))
