;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lazy On-Demand EMMU Plane-B Slab Precision Demotion Governor with Strict `<`
;;; GPU QSBR Reclamation (`runtime/residency/emmu-slab-demotion-governor.ss`,
;;; ADR-0081 x ADR-0096 x ADR-0101 x ADR-0102).
;;;
;;; Strict Zero-C & Plane-2 Guarantees:
;;;   - ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - Eliminates triple-residency memory bloat (`4 + 2 + 1 = 7 B/elem`) when
;;;     switching tiers via `'emmu/select-kv-tier`: holds strictly ONE
;;;     active precision slab at rest (`'fp32` 4B, `'fp16` 2B, or `'int8` 1B + scale).
;;;   - Monotone lossy demotion only (`'fp32 -> 'fp16 -> 'int8` or `'fp32 -> 'int8`);
;;;     upward promotion is rejected fail-closed (`'irreversible-lossy-promotion-denied`)
;;;     unless the caller supplies a fresh lossless FP32 re-prefill via `.reset-fp32-slab!`.
;;;   - `'fp16 -> 'int8` decodes block-by-block through a single-block `O(bt * hd)`
;;;     FP32 scratch buffer and quantizes via the real C11 `quantize-emmu-int8-kv-slab!`
;;;     kernel — NEVER re-materializing the full FP32 slab!
;;;   - Retired slabs are held in a GPU QSBR queue and released ONLY when
;;;     `retire_epoch < gpu_safe_epoch` (strict `<`, 1:1 with Lean 4 theorem
;;;     `qsbr_slab_strict_reclaim` and `quantized-delta-strata.ss`).

(import :clan/poo/object
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator
        :tao3k/kontinuum/runtime/residency/emmu-slab-quant-codecs
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export +slab-tier-ranks+
        slab-tier-rank
        slab-tier-bytes-per-elem
        slab-tier-half-bytes-per-elem
        slab-can-demote?
        slab-tier->attn-backend
        attn-backend->slab-tier
        compute-plane-a-bounds-from-f32
        EmmuSlabDemotionGovernorProto.
        make-emmu-slab-demotion-governor)

(def +slab-tier-ranks+
  '((fp32 . 0) (fp16 . 1) (int8 . 2) (mixed-q4 . 3)))

(def (slab-tier-rank (tier : :symbol)) => :fixnum
  (cond ((eq? tier 'fp32)     0)
        ((eq? tier 'fp16)     1)
        ((eq? tier 'int8)     2)
        ((eq? tier 'mixed-q4) 3)
        (else (error "slab-tier-rank: unknown EMMU slab tier" tier))))

(def (slab-tier-bytes-per-elem (tier : :symbol)) => :fixnum
  (cond ((eq? tier 'fp32) 4)
        ((eq? tier 'fp16) 2)
        ((eq? tier 'int8) 1)
        (else (error "slab-tier-bytes-per-elem: unknown integer-byte EMMU slab tier" tier))))

;; Exact half-byte (nibble) units per warm element (`4B=8, 2B=4, 1B=2, 0.5B=1`).
(def (slab-tier-half-bytes-per-elem (tier : :symbol)) => :fixnum
  (cond ((eq? tier 'fp32)     8)
        ((eq? tier 'fp16)     4)
        ((eq? tier 'int8)     2)
        ((eq? tier 'mixed-q4) 1)
        (else (error "slab-tier-half-bytes-per-elem: unknown EMMU slab tier" tier))))

(def (slab-can-demote? (from-tier : :symbol) (to-tier : :symbol)) => :boolean
  (fx< (slab-tier-rank from-tier) (slab-tier-rank to-tier)))

(def (slab-tier->attn-backend (tier : :symbol)) => :symbol
  (cond ((eq? tier 'fp32)     'fp32-batched-super32)
        ((eq? tier 'fp16)     'fp16-kv-2d-super32)
        ((eq? tier 'int8)     'int8-i8mm-kv-2d-super32)
        ((eq? tier 'mixed-q4) 'mixed-q8-q4-kv-2d-super32)
        (else (error "slab-tier->attn-backend: unknown tier" tier))))

(def (attn-backend->slab-tier (backend : :symbol))
  (cond ((eq? backend 'fp32-batched-super32)     'fp32)
        ((eq? backend 'fp16-kv-2d-super32)       'fp16)
        ((eq? backend 'int8-i8mm-kv-2d-super32)  'int8)
        ((eq? backend 'mixed-q8-q4-kv-2d-super32) 'mixed-q4)
        (else #f)))

(def EmmuSlabDemotionGovernorProto.
  (.o (:: @ [])
      n-kv-heads: 0
      n-blocks: 0
      blk-tokens: 0
      head-dim: 0
      n-sink: 0
      n-local: 0))

;; Construct a single-active-slab EMMU Plane-B demotion governor starting in `'fp32`.
;; Optional `k-min-u16`/`k-max-u16` preserve caller-supplied Plane-A envelopes;
;; otherwise they are lazily computed on first demotion.
(def (make-emmu-slab-demotion-governor (nkvh : :fixnum) (nblks : :fixnum)
                                       (btoks : :fixnum) (hdim : :fixnum)
                                       (k-init-f32 : :f32vector)
                                       (v-init-f32 : :f32vector)
                                       n-sink: (nsink 0)
                                       n-local: (nloc 0)
                                       k-min-u16: (kmin-in #f)
                                       k-max-u16: (kmax-in #f)
                                       blk-dom-u32: (bdom-in #f)
                                       blk-seq-u32: (bseq-in #f)
                                       cold-blocks: (cold-in '()))
  (let* ((per-side-elems (* nkvh nblks btoks hdim))
         (total-elems    (* 2 per-side-elems))
         (per-side-vecs  (* nkvh nblks btoks))
         (scale-bytes-i8 (* 2 per-side-vecs 4))
         (triple-payload (* total-elems 7))
         (triple-total   (+ triple-payload scale-bytes-i8)))
    (unless (and (fx> nkvh 0) (fx> nblks 0) (fx> btoks 0) (fx> hdim 0)
                 (= (f32vector-length k-init-f32) per-side-elems)
                 (= (f32vector-length v-init-f32) per-side-elems))
      (error "make-emmu-slab-demotion-governor: slab dimensions mismatch"
             nkvh nblks btoks hdim (f32vector-length k-init-f32) (f32vector-length v-init-f32)))
    (unless (and (fx>= nsink 0) (fx>= nloc 0) (fx<= (fx+ nsink nloc) nblks))
      (error "make-emmu-slab-demotion-governor: invalid sink/local anchor counts"
             nsink nloc nblks))
    (unless (slab-validate-cold-blocks cold-in nblks nsink nloc)
      (error "make-emmu-slab-demotion-governor: cold-blocks masks anchor block or out-of-range"
             cold-in nsink nloc nblks))
    (let ((cmask        (slab-make-cold-mask cold-in nblks))
          (tier-b       (box 'fp32))
          ;; Active slab payload boxed so retired copies can be cleared to `#f` for GC.
          (slab-b       (box (hash ("tier" 'fp32) ("k_f32" k-init-f32) ("v_f32" v-init-f32))))
          (act-pay-b    (box (* total-elems 4)))
          (act-scl-b    (box 0))
          ;; Explicit physical dense C11 buffer backing bytes (differs from logical
          ;; `active_payload_bytes` on `'mixed-q4` because ADR-0103 C11 kernel takes
          ;; parallel dense `k8[tok*hd]` + `k4[tok*hd/2]` indexed by `[kh, blk]`).
          (backing-b    (box (* total-elems 4)))
          (hot-blks-b   (box (* nkvh nblks)))
          (warm-blks-b  (box 0))
          (seql-mig-b   (box 0))
          ;; Each retired entry: `#(tier retire-epoch total-bytes payload-box)`
          (retired-b    (box '()))
          (kmin-b       (box kmin-in))
          (kmax-b       (box kmax-in))
          (bdom-b       (box bdom-in))
          (bseq-b       (box bseq-in))
          (peak-b       (box (* total-elems 4)))
          (last-scr-b   (box 0))
          (recl-cnt-b   (box 0))
          (recl-byt-b   (box 0))
          (dem-cnt-b    (box 0))
          (max-safe-b   (box -1))
          (max-ret-b    (box -1))
          (rej-ep-b     (box 0))
          (mtx          (make-completion-fifo-gate 'emmu-slab-demotion)))
      (def (with-lock thunk)
        (with-completion-fifo-gate mtx (thunk)))
      (def (f32vec-all-finite? (v : :f32vector)) => :boolean
        (let ((n (f32vector-length v)))
          (let lp ((i 0))
            (cond ((fx>= i n) #t)
                  ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
                  (else #f)))))
      (def (valid-retire-epoch? (rep : :integer)) => :boolean
        (and (>= rep 0) (>= rep (unbox max-safe-b))))
      (def (retired-bytes-sum)
        (let lp ((xs (unbox retired-b)) (acc 0))
          (if (null? xs) acc (lp (cdr xs) (+ acc (vector-ref (car xs) 2))))))
      (def (note-peak! extra)
        (let ((cur (+ (unbox act-pay-b) (unbox act-scl-b) (retired-bytes-sum) extra)))
          (when (> cur (unbox peak-b))
            (set-box! peak-b cur))))
      (def (ensure-plane-a! kf32)
        (if (and (unbox kmin-b) (unbox kmax-b))
          #t
          (let-values (((ok? rmin rmax)
                        (compute-plane-a-bounds-from-f32 kf32 nkvh nblks btoks hdim cold-mask: cmask)))
            (if (not ok?)
              #f
              (begin
                (set-box! kmin-b rmin)
                (set-box! kmax-b rmax)
                #t)))))
      (def (retire-current! rep (override-bytes #f) (clear-payload? #f))
        (let* ((old-tier (unbox tier-b))
               (old-tot  (if override-bytes override-bytes (+ (unbox act-pay-b) (unbox act-scl-b))))
               (old-box  (box (if clear-payload? #f (unbox slab-b)))))
          (when (> rep (unbox max-ret-b))
            (set-box! max-ret-b rep))
          (set-box! retired-b (cons (vector old-tier rep old-tot old-box) (unbox retired-b)))))
      (def (logical-mixed-payload hot warm)
        ;; Both K and V: `hot * bt * hd * 1 + warm * bt * (hd / 2)` times 2.
        (* 2 (+ (* hot btoks hdim)
                (* warm btoks (fxarithmetic-shift-right hdim 1)))))
      (def (mixed-backing-bytes)
        (let ((q4-side (* per-side-vecs (fxarithmetic-shift-right hdim 1))))
          (+ (* 2 per-side-elems) (* 2 q4-side) (* 2 scale-bytes-i8))))
      (def (commit-mixed-q4! btier k8 k8s v8 v8s k4 k4s v4 v4s
                             retire-epoch scr migs rsn (reuse-k8? #f))
        (let-values (((hot warm) (count-mixed-tiers btier (* nkvh nblks))))
          (if reuse-k8?
            (retire-current! retire-epoch 0 #t)
            (retire-current! retire-epoch))
          (set-box! tier-b 'mixed-q4)
          (set-box! slab-b (hash ("tier" 'mixed-q4) ("blk_tier_u8" btier)
                                 ("k8_u8" k8) ("k8_scales" k8s) ("v8_u8" v8) ("v8_scales" v8s)
                                 ("k4_u8" k4) ("k4_scales" k4s) ("v4_u8" v4) ("v4_scales" v4s)))
          (set-box! hot-blks-b hot)
          (set-box! warm-blks-b warm)
          (set-box! act-pay-b (logical-mixed-payload hot warm))
          (set-box! act-scl-b scale-bytes-i8)
          (set-box! backing-b (mixed-backing-bytes))
          (set-box! last-scr-b scr)
          (set-box! seql-mig-b (+ (unbox seql-mig-b) migs))
          (set-box! dem-cnt-b (+ (unbox dem-cnt-b) 1))
          (note-peak! scr)
          (values #t rsn (snapshot-unlocked))))
      (def (snapshot-unlocked)
        (let* ((ap (unbox act-pay-b))
               (as (unbox act-scl-b))
               (at (+ ap as))
               (rb (retired-bytes-sum))
               (rs (+ at rb)))
          (hash ("active_tier"            (unbox tier-b))
                ("active_backend"         (slab-tier->attn-backend (unbox tier-b)))
                ("active_slabs"           1)
                ("retired_slabs"          (length (unbox retired-b)))
                ("hot_blocks"             (unbox hot-blks-b))
                ("warm_blocks"            (unbox warm-blks-b))
                ("active_payload_bytes"   ap)
                ("active_scale_bytes"     as)
                ("active_bytes"           at)
                ("backing_buffer_bytes"   (unbox backing-b))
                ("retired_bytes"          rb)
                ("resident_bytes"         rs)
                ("fp32_bytes"             (* total-elems 4))
                ("triple_payload_bytes"   triple-payload)
                ("triple_residency_bytes" triple-total)
                ("peak_resident_bytes"    (unbox peak-b))
                ("last_scratch_bytes"     (unbox last-scr-b))
                ("reclaimed_slabs_total"  (unbox recl-cnt-b))
                ("reclaimed_bytes_total"  (unbox recl-byt-b))
                ("seqlock_migrations_total" (unbox seql-mig-b))
                ("demotions_total"        (unbox dem-cnt-b))
                ("max_gpu_safe_epoch"     (unbox max-safe-b))
                ("max_retire_epoch"       (unbox max-ret-b))
                ("rejected_epoch_total"   (unbox rej-ep-b)))))
      (.o (:: @ [EmmuSlabDemotionGovernorProto.])
          n-kv-heads: nkvh
          n-blocks:   nblks
          blk-tokens: btoks
          head-dim:   hdim
          n-sink:     nsink
          n-local:    nloc
          .active-tier: (lambda () (with-lock (lambda () (unbox tier-b))))
          .active-slab: (lambda () (with-lock (lambda () (unbox slab-b))))
          .reachable-backends:
            (lambda ()
              (with-lock
                (lambda ()
                  (let ((t (unbox tier-b)))
                    (cond ((eq? t 'fp32)
                           '(fp32-batched-super32 fp16-kv-2d-super32
                             int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
                          ((eq? t 'fp16)
                           '(fp16-kv-2d-super32 int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
                          ((eq? t 'int8)
                           '(int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
                          (else
                           '(mixed-q8-q4-kv-2d-super32)))))))
          .plane-a-bounds:
            (lambda ()
              (with-lock
                (lambda ()
                  (hash ("k_min_u16"   (unbox kmin-b))
                        ("k_max_u16"   (unbox kmax-b))
                        ("blk_dom_u32" (unbox bdom-b))
                        ("blk_seq_u32" (unbox bseq-b))))))
          .demote-to!:
            (lambda ((target-tier : :symbol) (retire-epoch : :integer))
              (with-lock
                (lambda ()
                  (let ((cur-tier (unbox tier-b)))
                    (cond
                     ((not (memq target-tier '(fp32 fp16 int8 mixed-q4)))
                      (values #f 'unknown-slab-tier (snapshot-unlocked)))
                     ((not (valid-retire-epoch? retire-epoch))
                      (set-box! rej-ep-b (+ (unbox rej-ep-b) 1))
                      (values #f 'retire-epoch-regression-denied (snapshot-unlocked)))
                     ((eq? cur-tier target-tier)
                      (values #t 'already-at-tier (snapshot-unlocked)))
                     ((not (slab-can-demote? cur-tier target-tier))
                      (values #f 'irreversible-lossy-promotion-denied (snapshot-unlocked)))
                     ((and (eq? cur-tier 'fp32) (eq? target-tier 'fp16))
                      (let* ((sl (unbox slab-b))
                             (kf (hash-get sl "k_f32"))
                             (vf (hash-get sl "v_f32")))
                        (if (not (ensure-plane-a! kf))
                          (values #f 'non-finite-slab (snapshot-unlocked))
                          (let-values (((okk k16) (encode-f32-slab->f16 kf nkvh nblks btoks hdim cmask)))
                            (if (not okk)
                              (values #f k16 (snapshot-unlocked))
                              (let-values (((okv v16) (encode-f32-slab->f16 vf nkvh nblks btoks hdim cmask)))
                                (if (not okv)
                                  (values #f v16 (snapshot-unlocked))
                                  (begin
                                    (retire-current! retire-epoch)
                                    (set-box! tier-b 'fp16)
                                    (set-box! slab-b (hash ("tier" 'fp16) ("k_u16" k16) ("v_u16" v16)))
                                    (set-box! act-pay-b (* total-elems 2))
                                    (set-box! act-scl-b 0)
                                    (set-box! backing-b (* total-elems 2))
                                    (set-box! last-scr-b 0)
                                    (set-box! dem-cnt-b (+ (unbox dem-cnt-b) 1))
                                    (note-peak! 0)
                                    (values #t 'demoted-fp32-to-fp16 (snapshot-unlocked))))))))))
                     ((and (eq? cur-tier 'fp32) (eq? target-tier 'int8))
                      (let* ((sl (unbox slab-b))
                             (kf (hash-get sl "k_f32"))
                             (vf (hash-get sl "v_f32")))
                        (if (not (ensure-plane-a! kf))
                          (values #f 'non-finite-slab (snapshot-unlocked))
                          (let-values (((okk ku8 ksc sk) (quantize-f32-slab->int8 kf nkvh nblks btoks hdim cmask)))
                            (if (not okk)
                              (values #f ku8 (snapshot-unlocked))
                              (let-values (((okv vu8 vsc sv) (quantize-f32-slab->int8 vf nkvh nblks btoks hdim cmask)))
                                (if (not okv)
                                  (values #f vu8 (snapshot-unlocked))
                                  (let ((scr (max sk sv)))
                                    (retire-current! retire-epoch)
                                    (set-box! tier-b 'int8)
                                    (set-box! slab-b (hash ("tier" 'int8)
                                                           ("k_u8" ku8) ("k_scales" ksc)
                                                           ("v_u8" vu8) ("v_scales" vsc)))
                                    (set-box! act-pay-b total-elems)
                                    (set-box! act-scl-b scale-bytes-i8)
                                    (set-box! backing-b (+ total-elems scale-bytes-i8))
                                    (set-box! last-scr-b scr)
                                    (set-box! dem-cnt-b (+ (unbox dem-cnt-b) 1))
                                    (note-peak! scr)
                                    (values #t 'demoted-fp32-to-int8 (snapshot-unlocked))))))))))
                     ((and (eq? cur-tier 'fp16) (eq? target-tier 'int8))
                      (let* ((sl  (unbox slab-b))
                             (k16 (hash-get sl "k_u16"))
                             (v16 (hash-get sl "v_u16")))
                        (let-values (((okk ku8 ksc sk) (demote-f16-slab->int8 k16 nkvh nblks btoks hdim cmask)))
                          (if (not okk)
                            (values #f ku8 (snapshot-unlocked))
                            (let-values (((okv vu8 vsc sv) (demote-f16-slab->int8 v16 nkvh nblks btoks hdim cmask)))
                              (if (not okv)
                                (values #f vu8 (snapshot-unlocked))
                                (let ((scr (max sk sv)))
                                  (retire-current! retire-epoch)
                                  (set-box! tier-b 'int8)
                                  (set-box! slab-b (hash ("tier" 'int8)
                                                         ("k_u8" ku8) ("k_scales" ksc)
                                                         ("v_u8" vu8) ("v_scales" vsc)))
                                  (set-box! act-pay-b total-elems)
                                  (set-box! act-scl-b scale-bytes-i8)
                                  (set-box! backing-b (+ total-elems scale-bytes-i8))
                                  (set-box! last-scr-b scr)
                                  (set-box! dem-cnt-b (+ (unbox dem-cnt-b) 1))
                                  (note-peak! scr)
                                  (values #t 'demoted-fp16-to-int8 (snapshot-unlocked)))))))))
                     ((and (eq? cur-tier 'int8) (eq? target-tier 'mixed-q4))
                      (let* ((sl (unbox slab-b))
                             (k8 (hash-get sl "k_u8")) (k8s (hash-get sl "k_scales"))
                             (v8 (hash-get sl "v_u8")) (v8s (hash-get sl "v_scales")))
                        (let-values (((okm btier k4 k4s v4 v4s _mode scr migs)
                                      (demote-int8->mixed-q4
                                        k8 k8s v8 v8s nkvh nblks btoks hdim
                                        nsink nloc cmask (unbox bdom-b) (unbox bseq-b))))
                          (if (not okm)
                            (values #f btier (snapshot-unlocked))
                            (commit-mixed-q4! btier k8 k8s v8 v8s k4 k4s v4 v4s
                                              retire-epoch scr migs 'demoted-int8-to-mixed-q4 #t)))))
                     ((and (eq? cur-tier 'fp32) (eq? target-tier 'mixed-q4))
                      (let* ((sl (unbox slab-b)) (kf (hash-get sl "k_f32")) (vf (hash-get sl "v_f32")))
                        (if (not (ensure-plane-a! kf))
                          (values #f 'non-finite-slab (snapshot-unlocked))
                          (let-values (((okk k8 k8s sk) (quantize-f32-slab->int8 kf nkvh nblks btoks hdim cmask)))
                            (if (not okk)
                              (values #f k8 (snapshot-unlocked))
                              (let-values (((okv v8 v8s sv) (quantize-f32-slab->int8 vf nkvh nblks btoks hdim cmask)))
                                (if (not okv)
                                  (values #f v8 (snapshot-unlocked))
                                  (let-values (((okm btier k4 k4s v4 v4s _mode sm migs)
                                                (demote-int8->mixed-q4
                                                  k8 k8s v8 v8s nkvh nblks btoks hdim
                                                  nsink nloc cmask (unbox bdom-b) (unbox bseq-b))))
                                    (if (not okm)
                                      (values #f btier (snapshot-unlocked))
                                      (commit-mixed-q4! btier k8 k8s v8 v8s k4 k4s v4 v4s
                                                        retire-epoch (max sk sv sm) migs
                                                        'demoted-fp32-to-mixed-q4))))))))))
                     ((and (eq? cur-tier 'fp16) (eq? target-tier 'mixed-q4))
                      (let* ((sl (unbox slab-b)) (k16 (hash-get sl "k_u16")) (v16 (hash-get sl "v_u16")))
                        (let-values (((okk k8 k8s sk) (demote-f16-slab->int8 k16 nkvh nblks btoks hdim cmask)))
                          (if (not okk)
                            (values #f k8 (snapshot-unlocked))
                            (let-values (((okv v8 v8s sv) (demote-f16-slab->int8 v16 nkvh nblks btoks hdim cmask)))
                              (if (not okv)
                                (values #f v8 (snapshot-unlocked))
                                (let-values (((okm btier k4 k4s v4 v4s _mode sm migs)
                                              (demote-int8->mixed-q4
                                                k8 k8s v8 v8s nkvh nblks btoks hdim
                                                nsink nloc cmask (unbox bdom-b) (unbox bseq-b))))
                                  (if (not okm)
                                    (values #f btier (snapshot-unlocked))
                                    (commit-mixed-q4! btier k8 k8s v8 v8s k4 k4s v4 v4s
                                                      retire-epoch (max sk sv sm) migs
                                                      'demoted-fp16-to-mixed-q4)))))))))
                     (else
                      (values #f 'unsupported-transition (snapshot-unlocked))))))))
          .reclaim-retired!:
            ;; Strict `<` GPU QSBR drain: releases retired slab iff `retire_epoch < gpu_safe_epoch`
            ;; with monotone `max-gpu-safe-epoch` tracking (negative epochs reclaim 0 slabs).
            (lambda ((gpu-safe-epoch : :integer))
              (with-lock
                (lambda ()
                  (let* ((regressed? (or (< gpu-safe-epoch 0)
                                         (< gpu-safe-epoch (unbox max-safe-b))))
                         (eff-safe   (if (< gpu-safe-epoch 0)
                                       -1
                                       (max gpu-safe-epoch (unbox max-safe-b)))))
                    (when (> eff-safe (unbox max-safe-b))
                      (set-box! max-safe-b eff-safe))
                    (let lp ((xs (unbox retired-b)) (keep '()) (rcnt 0) (rbyt 0) (bcnt 0))
                      (if (null? xs)
                        (begin
                          (set-box! retired-b (reverse keep))
                          (set-box! recl-cnt-b (+ (unbox recl-cnt-b) rcnt))
                          (set-box! recl-byt-b (+ (unbox recl-byt-b) rbyt))
                          (let ((snap (snapshot-unlocked)))
                            (hash-put! snap "reclaimed_slabs" rcnt)
                            (hash-put! snap "reclaimed_bytes" rbyt)
                            (hash-put! snap "qsbr_blocked_slabs" bcnt)
                            (hash-put! snap "gpu_safe_epoch" gpu-safe-epoch)
                            (hash-put! snap "effective_gpu_safe_epoch" eff-safe)
                            (hash-put! snap "epoch_regression_clamped" regressed?)
                            snap))
                        (let* ((ent  (car xs))
                               (rep  (vector-ref ent 1))
                               (ebyt (vector-ref ent 2))
                               (pbox (vector-ref ent 3)))
                          (if (and (>= gpu-safe-epoch 0) (< rep eff-safe))
                            (begin
                              ;; Drop strong vector reference immediately for GC reclamation.
                              (set-box! pbox #f)
                              (lp (cdr xs) keep (+ rcnt 1) (+ rbyt ebyt) bcnt))
                            (lp (cdr xs) (cons ent keep) rcnt rbyt (+ bcnt 1))))))))))
          .migrate-block-tier!:
            ;; Live per-block ADR-0104 C11 Seqlock migration (`Q4_WARM <-> Q8_HOT`) on `'mixed-q4`.
            (lambda ((kh : :fixnum) (blk : :fixnum) (wdom : :fixnum) (tgt-u8 : :fixnum))
              (with-lock
                (lambda ()
                  (let ((bdom (unbox bdom-b))
                        (bseq (unbox bseq-b)))
                    (cond
                     ((not (eq? (unbox tier-b) 'mixed-q4))
                      (values #f 'not-in-mixed-q4-tier (snapshot-unlocked)))
                     ((not (and (u32vector? bdom) (u32vector? bseq)))
                      (values #f 'missing-plane-a-seqlock (snapshot-unlocked)))
                     (else
                      (let ((sl (unbox slab-b)))
                        (with-catch
                          (lambda (e)
                            (display-exception e (host-console-error-port))
                            (values #f 'seqlock-migration-rejected (snapshot-unlocked)))
                          (lambda ()
                            (migrate-emmu-block-tier!
                              bdom bseq (hash-get sl "blk_tier_u8")
                              (hash-get sl "k8_u8") (hash-get sl "k8_scales")
                              (hash-get sl "v8_u8") (hash-get sl "v8_scales")
                              (hash-get sl "k4_u8") (hash-get sl "k4_scales")
                              (hash-get sl "v4_u8") (hash-get sl "v4_scales")
                              kh blk nkvh nblks btoks hdim wdom nsink nloc tgt-u8)
                            (let-values (((hot warm)
                                          (count-mixed-tiers (hash-get sl "blk_tier_u8") (* nkvh nblks))))
                              (set-box! hot-blks-b hot)
                              (set-box! warm-blks-b warm)
                              (set-box! act-pay-b (logical-mixed-payload hot warm))
                              (set-box! seql-mig-b (+ (unbox seql-mig-b) 1))
                              (values #t 'migrated (snapshot-unlocked))))))))))))
          .reset-fp32-slab!:
            ;; Only sanctioned way to restore `'fp32`: caller supplies a fresh lossless re-prefill.
            ;; Old active slab is retired safely through the exact same GPU QSBR queue.
            (lambda ((new-k-f32 : :f32vector) (new-v-f32 : :f32vector) (retire-epoch : :integer)
                     k-min-u16: (new-kmin #f) k-max-u16: (new-kmax #f))
              (with-lock
                (lambda ()
                  (cond
                   ((not (and (= (f32vector-length new-k-f32) per-side-elems)
                              (= (f32vector-length new-v-f32) per-side-elems)))
                    (values #f 'slab-length-mismatch (snapshot-unlocked)))
                   ((not (valid-retire-epoch? retire-epoch))
                    (set-box! rej-ep-b (+ (unbox rej-ep-b) 1))
                    (values #f 'retire-epoch-regression-denied (snapshot-unlocked)))
                   ((not (and (f32vec-all-finite? new-k-f32)
                              (f32vec-all-finite? new-v-f32)))
                    (values #f 'non-finite-slab (snapshot-unlocked)))
                   (else
                    (retire-current! retire-epoch)
                    (set-box! tier-b 'fp32)
                    (set-box! slab-b (hash ("tier" 'fp32) ("k_f32" new-k-f32) ("v_f32" new-v-f32)))
                    (set-box! act-pay-b (* total-elems 4))
                    (set-box! act-scl-b 0)
                    (set-box! backing-b (* total-elems 4))
                    (set-box! hot-blks-b (* nkvh nblks))
                    (set-box! warm-blks-b 0)
                    (set-box! kmin-b new-kmin)
                    (set-box! kmax-b new-kmax)
                    (set-box! last-scr-b 0)
                    (note-peak! 0)
                    (values #t 'reset-to-fp32 (snapshot-unlocked)))))))
          .telemetry-snapshot:
            (lambda () (with-lock snapshot-unlocked))))))
