;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batch & Decode Execution Contexts (`runtime/inference-engine/execution-engine-batch.ss`,
;;; split from `execution-engine.ss` under Ceiling XXXVII / M36e modularity closure).
;;;
;;; Strictly `< 200L`, zero C/FFI imports, `final: #t` typed records.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 dot-f32 axpy-f32! matvec-f32! softmax-f32!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 seq-edvm-manifold edvm-seq-manifold-dred-epoch
                 edvm-seq-manifold-plasticity-epoch edvm-seq-manifold-retracted-clause-mask
                 edvm-seq-manifold-l0-tlb edvm-seq-manifold-moe-residency-bank
                 edvm-manifold-observe-moe-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 intent-moe-bank? intent-moe-bank-physical-slab-store
                 intent-moe-bank-predicted-by-layer
                 intent-moe-coexist-prewave-sync! intent-moe-route-adaptive!
                 intent-moe-unpin-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
                 elastic-layer-moe-tape-receipt-admitted?
                 elastic-layer-moe-tape-receipt-records-emitted)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 physical-elastic-moe-store? physical-elastic-moe-store-eora-rank
                 physical-elastic-moe-classify-group-path
                 physical-elastic-moe-exec-readonly-group!
                 physical-elastic-moe-record-group-exec!
                 physical-elastic-moe-exec-expert-batch!
                 physical-elastic-moe-pack-layer-tape-256b!
                 physical-elastic-moe-prefetch-exact-window!)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb? l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/runtime/edvm/oestm-single-flight
                 make-epistemic-promise-key linear-dma-pool-create
                 make-single-flight-request single-flight-run-batch-srfi226!
                 single-flight-batch-receipt-agent-results
                 single-flight-batch-receipt-leader-waves
                 single-flight-batch-receipt-coalesced-followers))

(export (struct-out batch-row)
        (struct-out batch-context)
        (struct-out decode-context)
        batch-ctx-create
        batch-ctx-destroy!
        batch-ctx-tpb
        batch-reset!
        batch-push!
        batch-push-unmasked!
        batch-push-ex!
        batch-push-unmasked-ex!
        batch-push-probe-ex!
        batch-exec-rows-core!
        batch-exec!
        batch-result-token
        batch-spec-op-dispatches
        batch-looped-prelude-skips
        batch-l0-short-circuits
        batch-sf-leader-waves
        batch-sf-coalesced-followers
        batch-layer-major-waves
        batch-prewave-syncs
        batch-smp-parallel-waves
        batch-set-smp-workers!
        batch-attach-layer-tape-sink!
        batch-layer-tape-receipts
        batch-set-layer-slice-plan!
        batch-ensure-spec-ssm-ring!
        batch-advise-spec-ssm-ring-idle!
        batch-set-spec-ssm-capture!
        hybrid-ssm-commit-spec-row!
        hybrid-ssm-commit-ring-slot!
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!)

;; ── Typed Batch & Decode Records ─────────────────────────────────────────────

(defstruct batch-row
  (seq pos tok mask want-logits read-only? l0-key l0-fwht-lanes)
  transparent: #t
  final: #t)

(defstruct batch-context
  (model max-batch max-seq tpb rows count results logits-rows logits-fnv64
   hidden-rows
   spec-op-dispatches looped-prelude-skips
   l0-short-circuits sf-leader-waves sf-coalesced-followers
   layer-major-waves prewave-syncs
   smp-workers smp-parallel-waves tape-sink tape-receipts
   slice-start slice-end slice-flags
   ssm-ring ssm-ring-cap ssm-capture?)
  transparent: #t
  final: #t)

(defstruct decode-context
  (model max-seq-len)
  transparent: #t
  final: #t)

;; ── Batch & Decode Context Lifecycle ─────────────────────────────────────────

(def (batch-ctx-create model max-batch max-seq)
  (if (or (not (model-instance? model)) (<= max-batch 0) (<= max-seq 0))
    #f
    (let ((hrows (make-vector max-batch #f))
          (hdim  (max 1 (model-hidden-dim model))))
      (let lp ((i 0))
        (when (fx< i max-batch)
          (vector-set! hrows i (make-f32vector hdim 0.0))
          (lp (fx+ i 1))))
      (make-batch-context
        model max-batch max-seq (max 1 (model-tokens-per-block model))
        (make-vector max-batch #f) 0
        (make-s32vector max-batch 0)
        (make-vector max-batch #f)
        (make-u64vector max-batch 0)
        hrows
        0 0
        0 0 0
        0 0
        0 0 #f '()
        0 (model-n-layers model) 0
        #f 0 #f))))

(def (batch-ctx-destroy! _bc) (void))
(def (batch-ctx-tpb bc) (if (batch-context? bc) (batch-context-tpb bc) 16))

(def (batch-reset! bc)
  (when (batch-context? bc)
    (set! (batch-context-count bc) 0)
    (let ((m (batch-context-model bc)))
      (set! (batch-context-slice-start bc) 0)
      (set! (batch-context-slice-end bc) (model-n-layers m))
      (set! (batch-context-slice-flags bc) 0)
      (set! (batch-context-tape-receipts bc) '())
      (let ((ts (batch-context-tape-sink bc)))
        (when (vector? ts) (vector-set! ts 2 0)))))
  (void))

(def (%push-row! bc seq pos tok mask want-logits (read-only? #f) (l0-key #f) (l0-fwht #f))
  (if (or (not (batch-context? bc))
          (fx>= (batch-context-count bc) (batch-context-max-batch bc)))
    -1
    (let ((idx (batch-context-count bc)))
      (vector-set! (batch-context-rows bc) idx
                   (make-batch-row seq pos tok mask want-logits read-only? l0-key l0-fwht))
      (set! (batch-context-count bc) (fx+ idx 1))
      idx)))

(def (batch-push! bc seq pos tok mask) (%push-row! bc seq pos tok mask 1))
(def (batch-push-unmasked! bc seq pos tok) (%push-row! bc seq pos tok #f 1))
(def (batch-push-ex! bc seq pos tok mask wl) (%push-row! bc seq pos tok mask wl))
(def (batch-push-unmasked-ex! bc seq pos tok wl) (%push-row! bc seq pos tok #f wl))
(def (batch-push-probe-ex! bc seq pos tok mask wl read-only? (l0-key #f) (l0-fwht #f))
  (%push-row! bc seq pos tok mask wl (and read-only? #t) l0-key l0-fwht))

(def (batch-result-token bc idx)
  (if (and (batch-context? bc) (fx>= idx 0) (fx< idx (batch-context-max-batch bc)))
    (s32vector-ref (batch-context-results bc) idx) -1))

(def (batch-spec-op-dispatches bc) (if (batch-context? bc) (batch-context-spec-op-dispatches bc) 0))
(def (batch-looped-prelude-skips bc) (if (batch-context? bc) (batch-context-looped-prelude-skips bc) 0))
(def (batch-l0-short-circuits bc) (if (batch-context? bc) (batch-context-l0-short-circuits bc) 0))
(def (batch-sf-leader-waves bc) (if (batch-context? bc) (batch-context-sf-leader-waves bc) 0))
(def (batch-sf-coalesced-followers bc) (if (batch-context? bc) (batch-context-sf-coalesced-followers bc) 0))
(def (batch-layer-major-waves bc) (if (batch-context? bc) (batch-context-layer-major-waves bc) 0))
(def (batch-prewave-syncs bc) (if (batch-context? bc) (batch-context-prewave-syncs bc) 0))
(def (batch-smp-parallel-waves bc) (if (batch-context? bc) (batch-context-smp-parallel-waves bc) 0))
(def (batch-set-smp-workers! bc n) (when (batch-context? bc) (set! (batch-context-smp-workers bc) (fxmax 0 n))) (void))
(def (batch-layer-tape-receipts bc) (if (batch-context? bc) (reverse (batch-context-tape-receipts bc)) '()))

(def (batch-attach-layer-tape-sink! bc backend tape max-records pso-main pso-eora
                                    buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)
  (when (batch-context? bc)
    (set! (batch-context-tape-receipts bc) '())
    (set! (batch-context-tape-sink bc)
          (if (and backend (u8vector? tape))
            (vector backend tape 0 max-records pso-main pso-eora
                    buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)
            #f)))
  (void))

(def (batch-set-layer-slice-plan! bc start-l end-l flags)
  (when (batch-context? bc)
    (let ((nl (model-n-layers (batch-context-model bc))))
      (set! (batch-context-slice-start bc) (max 0 (min nl start-l)))
      (set! (batch-context-slice-end bc)   (max 0 (min nl (if (fx= end-l 0) nl end-l))))
      (set! (batch-context-slice-flags bc) flags)))
  (void))

(def (batch-ensure-spec-ssm-ring! bc model rows)
  (if (or (not (batch-context? bc)) (<= rows 0))
    0
    (begin
      (when (or (not (batch-context-ssm-ring bc))
                (< (batch-context-ssm-ring-cap bc) rows))
        (set! (batch-context-ssm-ring bc) (make-vector rows #f))
        (set! (batch-context-ssm-ring-cap bc) rows))
      1)))

(def (batch-advise-spec-ssm-ring-idle! bc model keep-rows)
  (if (not (batch-context? bc))
    0
    (let* ((cap (batch-context-ssm-ring-cap bc))
           (drop (max 0 (- cap keep-rows)))
           (sb (max 64 (model-ssm-snapshot-bytes model))))
      (when (and (> drop 0) (batch-context-ssm-ring bc))
        (let ((r (batch-context-ssm-ring bc)))
          (let lp ((i keep-rows))
            (when (fx< i cap) (vector-set! r i #f) (lp (fx+ i 1))))))
      (* drop sb))))

(def (batch-set-spec-ssm-capture! bc enable)
  (when (batch-context? bc)
    (set! (batch-context-ssm-capture? bc) (not (fx= enable 0))))
  (void))

(def (hybrid-ssm-commit-spec-row! model seq blk-idx bc row-idx)
  (if (and (batch-context? bc) (batch-context-ssm-ring bc)
           (fx>= row-idx 0) (fx< row-idx (batch-context-ssm-ring-cap bc)))
    (commit-ssm-state-to-seq! model seq blk-idx (vector-ref (batch-context-ssm-ring bc) row-idx))
    1))

(def (hybrid-ssm-commit-ring-slot! model seq win-blk bc ring-slot _fast _pos)
  (hybrid-ssm-commit-spec-row! model seq win-blk bc ring-slot))

(def (decode-ctx-create model max-seq-len) (and (model-instance? model) (make-decode-context model max-seq-len)))
(def (decode-ctx-destroy! _ctx) (void))

(def (model-decode-step! model _dctx seq pos tok allowed-mask-lo)
  (if (not (model-instance? model)) -1
    (let-values (((nt _logits _fnv)
                  (forward-row-step! model seq pos tok allowed-mask-lo #f 0 (model-n-layers model) #f)))
      nt)))

;; ── Core Row-Stepping Forward Driver (L0 Short-Circuit + Single-Flight) ──────

(def (%row-unmasked? mask) (or (not mask) (and (integer? mask) (<= mask 0))))

(def (%row-manifold-epochs seq)
  (let ((mf (seq-edvm-manifold seq)))
    (if mf
      (values (edvm-seq-manifold-plasticity-epoch mf) (edvm-seq-manifold-dred-epoch mf)
              (edvm-seq-manifold-retracted-clause-mask mf) (edvm-seq-manifold-l0-tlb mf))
      (values 0 0 0 #f))))

;; Side-effect-sound Single-Flight coalescing equivalence predicate:
;; requires exact `(pos, tok, mask, wl?, plasticityEpoch, dredEpoch, retractedMask)`
;; AND provable KV/SSM custody (`eq? seq_leader seq_follower` OR both read-only probes).
(def (%rows-side-effect-safe-coalescable? r1 wl1 pep1 dep1 ret1 r2 wl2 pep2 dep2 ret2)
  (and (fx= (batch-row-pos r1) (batch-row-pos r2)) (fx= (batch-row-tok r1) (batch-row-tok r2))
       (equal? (batch-row-mask r1) (batch-row-mask r2)) (eq? wl1 wl2)
       (fx= pep1 pep2) (fx= dep1 dep2) (= ret1 ret2)
       (or (eq? (batch-row-seq r1) (batch-row-seq r2))
           (and (batch-row-read-only? r1) (batch-row-read-only? r2)))))

(def (%rows-distinct-seqs? rows pend)
  (let lp ((ps pend) (seen '()))
    (if (null? ps) #t
      (let ((s (batch-row-seq (vector-ref rows (car ps)))))
        (if (memq s seen) #f (lp (cdr ps) (cons s seen)))))))

(def (%exec-dense-moe-expert-group! wg wu wd e xbs-vec gate-bs up-bs act-bs outs-vec g hdim moed act-fn)
  (let ((go (fx* e moed hdim))
        (do (fx* e hdim moed)))
    (let rlp ((r 0))
      (when (##fx< r moed)
        (let ((ro (##fx+ go (##fx* r hdim))))
          (let jlp ((j 0))
            (when (##fx< j g)
              (let ((xb (##vector-ref xbs-vec j)))
                (##f32vector-set! (##vector-ref gate-bs j) r (dot-f32 wg ro xb 0 hdim))
                (##f32vector-set! (##vector-ref up-bs   j) r (dot-f32 wu ro xb 0 hdim)))
              (jlp (##fx+ j 1)))))
        (rlp (##fx+ r 1))))
    (let jlp ((j 0))
      (when (##fx< j g)
        (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) moed)
        (jlp (##fx+ j 1))))
    (let rlp ((r 0))
      (when (##fx< r hdim)
        (let ((ro (##fx+ do (##fx* r moed))))
          (let jlp ((j 0))
            (when (##fx< j g)
              (##f32vector-set! (##vector-ref outs-vec j) r
                                (dot-f32 wd ro (##vector-ref act-bs j) 0 moed))
              (jlp (##fx+ j 1)))))
        (rlp (##fx+ r 1))))))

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
  (if (vector-ref job 0)
    (let* ((ps (vector-ref job 1)) (sl (vector-ref job 2))
           (path (vector-ref job 3)) (ms (vector-ref job 4)) (gsz (vector-ref job 5))
           (rk (physical-elastic-moe-store-eora-rank ps))
           (vx (if (fx> rk (f32vector-length svx)) (make-f32vector rk 0.0) svx)))
      (%fill-group-io! ms xb-v gxbs gouts)
      (physical-elastic-moe-exec-readonly-group!
        ps sl path gxbs gate-v up-v act-v gouts gsz act-fn vx))
    (let ((eid (vector-ref job 1)) (ms (vector-ref job 2)) (gsz (vector-ref job 3)))
      (%fill-group-io! ms xb-v gxbs gouts)
      (%exec-dense-moe-expert-group!
        (layer-weights-moe-w-gate lw) (layer-weights-moe-w-up lw)
        (layer-weights-moe-w-down lw) eid gxbs gate-v up-v act-v gouts gsz hdim moed act-fn))))

(def (%exec-groups-smp-or-serial! bc l lw ordered-groups xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn)
  (let* ((cfg   (batch-context-smp-workers bc))
         (eff-w (if (fx> cfg 0) cfg (if (fx>= hdim 128) 4 1)))
         (par-l '()) (ser-l '()))
    (for-each
      (lambda (g)
        (let* ((ps (car g)) (bk (cadr g)) (gram? (caddr g)) (eid (cadddr g))
               (members (reverse (car (cddddr g)))) (gsz (length members)))
          (if (physical-elastic-moe-store? ps)
            (let-values (((path sl ro?) (physical-elastic-moe-classify-group-path ps bk l eid gram?)))
              (when (eq? path 'fail-closed)
                (error "physical-elastic-moe-exec-expert-batch!: fail-closed seal violation" l eid))
              (if ro?
                (set! par-l (cons (vector #t ps sl path members gsz) par-l))
                (set! ser-l (cons (vector ps bk gram? eid members gsz) ser-l))))
            (set! par-l (cons (vector #f eid members gsz) par-l)))))
      ordered-groups)
    (let* ((par-v (list->vector (reverse par-l)))
           (n-par (vector-length par-v)))
      (if (and (fx> eff-w 1) (fx>= n-par 2))
        (let* ((nw     (fxmin eff-w n-par))
               (cursor (make-atomic-fxbox 0))
               (wkrs   (make-vector nw #f)))
          (let spawn ((w 0))
            (when (fx< w nw)
              (vector-set! wkrs w
                (host-thread-spawn/name
                  (string->symbol (string-append "edvm-moe-grp-" (number->string w)))
                  (lambda ()
                    (let ((w-gxbs (make-vector m #f)) (w-gouts (make-vector m #f))
                          (w-gate (make-vector m #f)) (w-up (make-vector m #f))
                          (w-act  (make-vector m #f)) (w-svx (make-f32vector 16 0.0)))
                      (let init ((j 0))
                        (when (fx< j m)
                          (vector-set! w-gate j (make-f32vector moed 0.0))
                          (vector-set! w-up   j (make-f32vector moed 0.0))
                          (vector-set! w-act  j (make-f32vector moed 0.0))
                          (init (fx+ j 1))))
                      (let lp ()
                        (let ((gi (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
                          (when (fx< gi n-par)
                            (%run-par-job! (vector-ref par-v gi) lw xb-v
                                           w-gxbs w-gouts w-gate w-up w-act w-svx hdim moed act-fn)
                            (lp))))))))
              (spawn (fx+ w 1))))
          (let join ((w 0))
            (when (fx< w nw) (host-thread-join! (vector-ref wkrs w)) (join (fx+ w 1))))
          (set! (batch-context-smp-parallel-waves bc) (fx+ (batch-context-smp-parallel-waves bc) 1)))
        (let ((s-svx (make-f32vector 16 0.0)))
          (let slp ((i 0))
            (when (fx< i n-par)
              (%run-par-job! (vector-ref par-v i) lw xb-v gxbs gouts gate-v up-v act-v s-svx hdim moed act-fn)
              (slp (fx+ i 1))))))
      (let tel ((i 0))
        (when (fx< i n-par)
          (let ((job (vector-ref par-v i)))
            (when (vector-ref job 0)
              (physical-elastic-moe-record-group-exec! (vector-ref job 1) (vector-ref job 3) (vector-ref job 5))))
          (tel (fx+ i 1))))
      (for-each
        (lambda (sj)
          (%fill-group-io! (vector-ref sj 4) xb-v gxbs gouts)
          (physical-elastic-moe-exec-expert-batch!
            (vector-ref sj 0) (vector-ref sj 1) l (vector-ref sj 3) gxbs gate-v up-v act-v gouts
            (vector-ref sj 5) act-fn (vector-ref sj 2)))
        (reverse ser-l)))))

(def (%prefetch-next-layer-windows! row-banks m next-l)
  (let lp ((p 0) (seen '()))
    (when (fx< p m)
      (let ((bk (vector-ref row-banks p)))
        (if (and (intent-moe-bank? bk) (not (memq bk seen)))
          (let ((ps (intent-moe-bank-physical-slab-store bk))
                (pv (intent-moe-bank-predicted-by-layer bk)))
            (when (and (physical-elastic-moe-store? ps) (vector? pv) (fx< next-l (vector-length pv)))
              (let ((hints (vector-ref pv next-l)))
                (when (pair? hints)
                  (physical-elastic-moe-prefetch-exact-window! ps bk next-l hints max-admit: 2))))
            (lp (fx+ p 1) (cons bk seen)))
          (lp (fx+ p 1) seen))))))

;; Layer-Major Expert-Grouped Batch Execution (`layer -> expert-group -> batch-rows`):
;; Preserves 0-ULP bit-exact parity with serial B=1 by accumulating each row's active
;; experts in exact `chosen` order while reading & decoding each shared expert's
;; weights/exact-window slot ONCE across all co-routed rows in Layer `l`.
(def (%exec-layer-major-batch! model bc rows pend m row-wl? sl-s sl-e nl-phys res lrows lfnv on-row-logits)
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
         (xb-v   (make-vector m #f)) (xb2-v  (make-vector m #f))
         (rlog-v (and (> nexp 0) (make-vector m #f))) (rscr-v (and (> nexp 0) (make-vector m #f)))
         (gate-v (and (> nexp 0) (make-vector m #f))) (up-v   (and (> nexp 0) (make-vector m #f)))
         (act-v  (and (> nexp 0) (make-vector m #f))) (gxbs   (and (> nexp 0) (make-vector m #f)))
         (gouts  (and (> nexp 0) (make-vector m #f))) (syncs  0))
    ;; 1. Single prewave coexistence sync per distinct `intent-moe-bank` across the whole wave.
    (let slp ((p 0) (seen '()))
      (when (fx< p m)
        (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
               (mf  (seq-edvm-manifold (batch-row-seq r)))
               (bk  (and mf (edvm-seq-manifold-moe-residency-bank mf))))
          (vector-set! xb-v p (make-f32vector hdim 0.0)) (vector-set! xb2-v p (make-f32vector hdim 0.0))
          (when (> nexp 0)
            (vector-set! rlog-v p (make-f32vector nexp 0.0)) (vector-set! rscr-v p (make-f32vector nexp 0.0))
            (vector-set! gate-v p (make-f32vector moed 0.0)) (vector-set! up-v   p (make-f32vector moed 0.0))
            (vector-set! act-v  p (make-f32vector moed 0.0)))
          (if (and (intent-moe-bank? bk) (not (memq bk seen)))
            (begin (intent-moe-coexist-prewave-sync! bk) (set! syncs (fx+ syncs 1)) (slp (fx+ p 1) (cons bk seen)))
            (slp (fx+ p 1) seen)))))
    (set! (batch-context-layer-major-waves bc) (fx+ (batch-context-layer-major-waves bc) 1))
    (set! (batch-context-prewave-syncs bc) (fx+ (batch-context-prewave-syncs bc) syncs))
    ;; 2. Embedding lookup once when slice starts at layer 0.
    (when (fx= sl-s 0)
      (let elp ((p 0))
        (when (fx< p m)
          (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
            (forward-row-embed! model (batch-row-tok r) (vector-ref hrows idx)))
          (elp (fx+ p 1)))))
    ;; 3. Layer-major loop `l = sl-s .. sl-e - 1`.
    (let llp ((l sl-s))
      (when (fx< l sl-e)
        (let ((lw (vector-ref lvec l)))
          ;; 3a. Attention/SSM + Post-Attn Residual + FFN RMSNorm across all m rows.
          (let alp ((p 0))
            (when (fx< p m)
              (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
                (forward-row-layer-attn-and-ffn-norm!
                  model l l (batch-row-seq r) (batch-row-pos r)
                  (vector-ref hrows idx) (vector-ref xb-v p) (vector-ref xb2-v p) #f))
              (alp (fx+ p 1))))
          ;; 3b. Zero FFN outputs and execute Dense FFN or Expert-Grouped Multi-Row MoE.
          (let zlp ((p 0))
            (when (fx< p m)
              (let ((ob (vector-ref xb2-v p)))
                (let clp ((k 0)) (when (##fx< k hdim) (##f32vector-set! ob k 0.0) (clp (##fx+ k 1)))))
              (zlp (fx+ p 1))))
          (if (fx<= nexp 0)
            (let dlp ((p 0))
              (when (fx< p m)
                (forward-row-exec-dense-ffn! model lw (vector-ref xb-v p) (vector-ref xb2-v p))
                (dlp (fx+ p 1))))
            (let ((row-chosen (make-vector m '()))
                  (row-wsum   (make-f64vector m 1.0))
                  (row-pinned (make-vector m '()))
                  (row-banks  (make-vector m #f))
                  (row-eouts  (make-vector m #f))
                  (rbias      (layer-weights-moe-router-bias lw))
                  (groups     '()))
              ;; Route every row in Layer `l` and group co-routed rows by `(pstore, bank, gram?, eid)`.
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
                      (let* ((klen (length chosen))
                             (eo   (make-vector klen #f))
                             (ws   (let sl ((es chosen) (s 0.0))
                                     (if (null? es) (if (fl> s 0.0) s 1.0)
                                       (sl (cdr es) (fl+ s (f32vector-ref rscores (car es))))))))
                        (vector-set! row-chosen p chosen)
                        (f64vector-set! row-wsum p ws)
                        (vector-set! row-pinned p pinned)
                        (vector-set! row-eouts p eo)
                        (let gl ((es chosen) (ki 0))
                          (when (pair? es)
                            (let* ((eid (car es))
                                   (ob  (make-f32vector hdim 0.0)))
                              (vector-set! eo ki ob)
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
              ;; Execute each unique `(pstore, bank, gram?, eid)` group ONCE across all co-routed rows
              ;; via lock-free two-phase SMP fork-join + optional live 256B layer superwave tape capture.
              (try
                (let ((ordered-groups (reverse groups)))
                  (%emit-live-layer-tape! bc l ordered-groups)
                  (%exec-groups-smp-or-serial!
                    bc l lw ordered-groups xb-v gate-v up-v act-v gxbs gouts m hdim moed act-fn))
                ;; Accumulate each row's expert outputs in EXACT `chosen` order (0-ULP parity with B=1!).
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
                ;; Cross-layer (`l -> l+1`) bounded exact-window lookahead prefetch (0 B in elastic/pressure).
                (when (fx< (fx+ l 1) sl-e)
                  (%prefetch-next-layer-windows! row-banks m (fx+ l 1)))
                ;; Optional shared expert across all m rows.
                (when (and (> shd 0) (layer-weights-moe-sh-gate lw))
                  (let ((sg (make-f32vector shd 0.0)) (su (make-f32vector shd 0.0))
                        (sa (make-f32vector shd 0.0)) (so (make-f32vector hdim 0.0)))
                    (let slp ((p 0))
                      (when (fx< p m)
                        (let ((xb (vector-ref xb-v p)))
                          (matvec-f32! (layer-weights-moe-sh-gate lw) xb sg shd hdim)
                          (matvec-f32! (layer-weights-moe-sh-up lw)   xb su shd hdim)
                          (act-fn sg su sa shd)
                          (matvec-f32! (layer-weights-moe-sh-down lw) sa so hdim shd)
                          (axpy-f32! 1.0 so 0 (vector-ref xb2-v p) 0 hdim))
                        (slp (fx+ p 1))))))
                (finally
                  (let ulp ((p 0))
                    (when (fx< p m)
                      (let ((bk (vector-ref row-banks p))
                            (pn (vector-ref row-pinned p)))
                        (when (and (intent-moe-bank? bk) (not (null? pn)))
                          (intent-moe-unpin-experts! bk l pn)))
                      (ulp (fx+ p 1))))))))
          ;; 3c. Plasticity cone epilogue + Post-FFN norm + Residual add across all m rows.
          (let elp ((p 0))
            (when (fx< p m)
              (let* ((idx (vector-ref p-idxs p))
                     (r   (vector-ref rows idx)))
                (forward-row-layer-ffn-epilogue!
                  model l (batch-row-seq r) (vector-ref xb-v p) (vector-ref xb2-v p) (vector-ref hrows idx)))
              (elp (fx+ p 1)))))
        (llp (fx+ l 1))))
    ;; 4. Finalize norm + LM-Head when final physical layer was included.
    (when (fx>= sl-e nl-phys)
      (let flp ((p 0))
        (when (fx< p m)
          (let* ((idx (vector-ref p-idxs p))
                 (r   (vector-ref rows idx)))
            (let-values (((nt logits fnv)
                          (forward-row-finalize-logits!
                            model (vector-ref hrows idx) (vector-ref xb-v p)
                            (batch-row-mask r) (vector-ref row-wl? idx))))
              (s32vector-set! res idx nt)
              (vector-set! lrows idx logits)
              (u64vector-set! lfnv idx fnv)
              (when (procedure? on-row-logits) (on-row-logits idx logits fnv))))
          (flp (fx+ p 1)))))))

(def (batch-exec-rows-core! model bc compute-logits on-row-logits)
  (let* ((n       (batch-context-count bc))
         (rows    (batch-context-rows bc))
         (res     (batch-context-results bc))
         (lrows   (batch-context-logits-rows bc))
         (lfnv    (batch-context-logits-fnv64 bc))
         (sl-s    (batch-context-slice-start bc))
         (sl-e    (batch-context-slice-end bc))
         (nl-phys (model-n-layers model))
         (full-l? (and (fx= sl-s 0) (fx>= sl-e nl-phys)))
         (cap?    (and (batch-context-ssm-capture? bc) (batch-context-ssm-ring bc)))
         (nl      (model-logical-cache-slots model))
         (row-pep (make-vector n 0))
         (row-dep (make-vector n 0))
         (row-ret (make-vector n 0))
         (row-wl? (make-vector n #f))
         (done?   (make-vector n #f))
         (l0-hits 0)
         (pending-idxs '()))
    ;; Pass 1: Epoch- & retraction-fenced `L0` Epistemic Morphism TLB Short-Circuit (`0` GPU wakes).
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r   (vector-ref rows i))
               (wl? (or (not (fx= compute-logits 0)) (not (fx= (batch-row-want-logits r) 0)))))
          (vector-set! row-wl? i wl?)
          (let-values (((pep dep ret tlb) (%row-manifold-epochs (batch-row-seq r))))
            (vector-set! row-pep i pep)
            (vector-set! row-dep i dep)
            (vector-set! row-ret i ret)
            (if (and full-l? (not wl?) (%row-unmasked? (batch-row-mask r))
                     (not cap?) (l0-morphism-tlb? tlb)
                     (symbol? (batch-row-l0-key r)) (vector? (batch-row-l0-fwht-lanes r)))
              (let-values (((hit? val _wakes)
                            (l0-morphism-tlb-lookup-and-run
                              tlb (batch-row-l0-key r) (batch-row-l0-fwht-lanes r)
                              pep dep (list (batch-row-pos r) (batch-row-tok r) ret))))
                (if (and hit? (fixnum? val))
                  (begin
                    (s32vector-set! res i val)
                    (vector-set! lrows i #f)
                    (u64vector-set! lfnv i 0)
                    (vector-set! done? i #t)
                    (set! l0-hits (fx+ l0-hits 1)))
                  (set! pending-idxs (cons i pending-idxs))))
              (set! pending-idxs (cons i pending-idxs)))))
        (lp (fx+ i 1))))
    (when (fx> l0-hits 0)
      (set! (batch-context-l0-short-circuits bc)
        (fx+ (batch-context-l0-short-circuits bc) l0-hits)))
    ;; Pass 2: Side-effect-sound `SRFI-226` Single-Flight Coalescing (`K -> 1` leader wave).
    (let* ((pend (reverse pending-idxs))
           (m    (length pend)))
      (when (fx> m 0)
        (let* ((gid-vec (make-vector n -1))
               (leaders '())
               (next-g  0)
               (has-dup? #f))
          ;; Assign collision-free canonical group IDs strictly via `%rows-side-effect-safe-coalescable?`.
          (for-each
            (lambda (i)
              (let ((ri (vector-ref rows i)))
                (let flp ((ls leaders))
                  (if (null? ls)
                    (begin
                      (vector-set! gid-vec i next-g)
                      (set! leaders (cons (cons i next-g) leaders))
                      (set! next-g (fx+ next-g 1)))
                    (let* ((li (caar ls))
                           (lg (cdar ls)))
                      (if (and (not cap?)
                               (%rows-side-effect-safe-coalescable?
                                 (vector-ref rows li) (vector-ref row-wl? li)
                                 (vector-ref row-pep li) (vector-ref row-dep li) (vector-ref row-ret li)
                                 ri (vector-ref row-wl? i)
                                 (vector-ref row-pep i) (vector-ref row-dep i) (vector-ref row-ret i)))
                        (begin (vector-set! gid-vec i lg) (set! has-dup? #t))
                        (flp (cdr ls))))))))
            pend)
          (if (not has-dup?)
            ;; Layer-major expert-grouped execution for eligible B > 1 distinct-sequence batches;
            ;; falls back seamlessly to direct row-stepping for B = 1, SSM capture, looped models,
            ;; or multi-row batches sharing a sequence object.
            (if (and (fx> m 1) (not cap?) (fx> sl-e sl-s)
                     (not (and (model-prop model 'loop-adapter #f) (> (model-loop-passes model) 1)))
                     (%rows-distinct-seqs? rows pend))
              (%exec-layer-major-batch! model bc rows pend m row-wl? sl-s sl-e nl-phys res lrows lfnv on-row-logits)
              (for-each
                (lambda (i)
                  (let* ((r    (vector-ref rows i))
                         (cvec (and cap? (< i (batch-context-ssm-ring-cap bc))
                                    (let ((v (make-vector (max 1 nl) #f)))
                                      (vector-set! (batch-context-ssm-ring bc) i v)
                                      v)))
                         (wl?  (vector-ref row-wl? i))
                         (hbuf (vector-ref (batch-context-hidden-rows bc) i)))
                    (let-values (((nt logits fnv)
                                  (forward-row-step! model (batch-row-seq r) (batch-row-pos r)
                                                     (batch-row-tok r) (batch-row-mask r)
                                                     wl? sl-s sl-e cvec hbuf)))
                      (when (fx>= sl-e nl-phys)
                        (s32vector-set! res i nt)
                        (vector-set! lrows i logits)
                        (u64vector-set! lfnv i fnv)
                        (when (procedure? on-row-logits)
                          (on-row-logits i logits fnv))))))
                pend))
            ;; Live `SRFI-226` Single-Flight Coalescer with Linear Exact-Once DMA Custody
            (let* ((pool (linear-dma-pool-create (fxmax 1 next-g)))
                   (wbytes (fxmax 64 (model-kv-block-bytes model)))
                   (reqs
                     (map (lambda (i)
                            (let* ((r   (vector-ref rows i))
                                   (gid (vector-ref gid-vec i))
                                   (key (make-epistemic-promise-key
                                          gid (vector-ref row-pep i) (vector-ref row-dep i)
                                          (fx+ (fx* (batch-row-pos r) 131) (batch-row-tok r))))
                                   (wl? (vector-ref row-wl? i))
                                   (hbuf (vector-ref (batch-context-hidden-rows bc) i)))
                              (make-single-flight-request
                                (string->symbol (string-append "row-" (number->string i)))
                                key wbytes
                                (lambda ()
                                  (let-values (((nt logits fnv)
                                                (forward-row-step! model (batch-row-seq r) (batch-row-pos r)
                                                                   (batch-row-tok r) (batch-row-mask r)
                                                                   wl? sl-s sl-e #f hbuf)))
                                    (vector nt logits fnv hbuf))))))
                          pend))
                   (rcpt (single-flight-run-batch-srfi226! pool reqs))
                   (rlist (single-flight-batch-receipt-agent-results rcpt)))
              (set! (batch-context-sf-leader-waves bc)
                (fx+ (batch-context-sf-leader-waves bc)
                     (single-flight-batch-receipt-leader-waves rcpt)))
              (set! (batch-context-sf-coalesced-followers bc)
                (fx+ (batch-context-sf-coalesced-followers bc)
                     (single-flight-batch-receipt-coalesced-followers rcpt)))
              (for-each
                (lambda (i)
                  (let* ((sym  (string->symbol (string-append "row-" (number->string i))))
                         (cell (assq sym rlist))
                         (vec  (and cell (cdr cell))))
                    (when (vector? vec)
                      (let ((nt     (vector-ref vec 0))
                            (logits (vector-ref vec 1))
                            (fnv    (vector-ref vec 2))
                            (src-h  (vector-ref vec 3))
                            (dst-h  (vector-ref (batch-context-hidden-rows bc) i)))
                        (when (and (fx< sl-e nl-phys) (f32vector? src-h) (f32vector? dst-h)
                                   (not (eq? src-h dst-h)))
                          (let ((hlen (fxmin (f32vector-length src-h) (f32vector-length dst-h))))
                            (let hlp ((k 0))
                              (when (fx< k hlen)
                                (f32vector-set! dst-h k (f32vector-ref src-h k))
                                (hlp (fx+ k 1))))))
                        (when (fx>= sl-e nl-phys)
                          (s32vector-set! res i nt)
                          (vector-set! lrows i logits)
                          (u64vector-set! lfnv i fnv)
                          (when (procedure? on-row-logits)
                            (on-row-logits i logits fnv)))))))
                pend))))))
    (set! (batch-context-spec-op-dispatches bc)
      (+ (batch-context-spec-op-dispatches bc) (* n (max 1 (- sl-e sl-s)))))
    (when (and (> (model-loop-passes model) 1) (> (model-loop-core-start model) 0) (> n 1))
      (set! (batch-context-looped-prelude-skips bc)
        (+ (batch-context-looped-prelude-skips bc) (- n 1))))
    n))

(def (batch-exec! model bc _det)
  (if (or (not (model-instance? model)) (not (batch-context? bc)))
    -1
    (batch-exec-rows-core! model bc 1 #f)))
