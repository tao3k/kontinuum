;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Split Gate+Up (`ffn_gate_exps` + `ffn_up_exps`) & Multi-Quant Superblock
;;; (`IQ4_XS`/`Q4_K`/`Q5_K`/`Q6_K`/`Q8_0`/`Q4_0`) Operations for the Law 32/36
;;; Pre-Wired Expert Slab Driver (`runtime/wavefront/pre-wired-split-moe-ops.ss`).
;;;
;;; Keeps `pre-wired-transient-staging.ss` and `pre-wired-expert-slab-driver.ss`
;;; compact while providing 0-ULP split 4-slice Gate+Up (`<= 11` buffers) and
;;; 8-slice Down-Accum (`<= 12` buffers) dispatch packing with zero monolithic
;;; expert tensor allocations.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        "device-program.ss"
        "epistemic-collapse-moe-fastpath.ss"
        "pre-wired-transient-staging.ss"
        "expert-slab-split-ind.ss")

(export
  +split-ggml-q4-0+
  +split-ggml-q5-0+
  +split-ggml-q8-0+
  +split-ggml-q4-k+
  +split-ggml-q5-k+
  +split-ggml-q6-k+
  +split-ggml-iq4-xs+
  split-gu-dtype-supported?
  split-dn-dtype-supported?
  pre-wired-ndb1-min-stage-cap
  pre-wired-select-adaptive-stage-cap
  (struct-out pre-wired-split-up-staging)
  pre-wired-split-up-staging-create!
  pre-wired-split-up-staging-close!
  pre-wired-split-up-staging-set-layer-stride!
  pre-wired-split-up-staging-stage-chunk!
  pre-wired-split-stage-chunk-with-preadvise!
  pre-wired-split-up-advise-expert!
  pre-wired-split-resolve-layer-psos
  pre-wired-split-build-4args
  pre-wired-split-pack-b1-dispatches!
  pre-wired-split-pack-batch-dispatches!
  pre-wired-split-pack-grouped-dispatches!
  pre-wired-split-attach-ind!
  pre-wired-split-sync-ind-unbind!
  pre-wired-split-sync-ind-bind!
  pre-wired-split-try-ind!
  pre-wired-split-try-ind-b1!
  pre-wired-split-ind-batch-ready?
  pre-wired-split-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +split-ggml-q4-0+   2)
(def +split-ggml-q5-0+   6)
(def +split-ggml-q8-0+   8)
(def +split-ggml-q4-k+  12)
(def +split-ggml-q5-k+  13)
(def +split-ggml-q6-k+  14)
(def +split-ggml-iq4-xs+ 23)

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (split-gu-dtype-supported? (gt : :fixnum)) => :boolean
  (or (fx= gt +split-ggml-q4-0+)
      (fx= gt +split-ggml-q8-0+)
      (fx= gt +split-ggml-q4-k+)
      (fx= gt +split-ggml-q5-k+)
      (fx= gt +split-ggml-iq4-xs+)))

(def (split-dn-dtype-supported? (gt : :fixnum)) => :boolean
  (or (fx= gt +split-ggml-q4-0+)
      (fx= gt +split-ggml-q5-0+)
      (fx= gt +split-ggml-q8-0+)
      (fx= gt +split-ggml-q4-k+)
      (fx= gt +split-ggml-q5-k+)
      (fx= gt +split-ggml-q6-k+)))

;; Lean 4 `MGS-1` (`NDB-1`): exact 128 MiB Tier-2 staging minimum-slot bound
;; `min(48, max(16, floor(128 MiB / slice-bytes)))` preventing staging bloat on
;; wide heterogeneous slices (`Q4_K_M`, `Q6_K`) and reclaiming Tier-1 Hot-Core slots.
(def (pre-wired-ndb1-min-stage-cap (slice-bytes : :integer)) => :fixnum
  (if (<= slice-bytes 0)
    48
    (let ((fit (:- (quotient 134217728 slice-bytes) :fixnum)))
      (fxmin 48 (fxmax 16 fit)))))

;; Lean 4 `NDB-1`/`NDB-2`: select largest shared Tier-2 staging capacity in
;; `[min-sc .. max-sc]` that keeps total wired MiB strictly within `budget-mib`
;; and staging <= 128 MiB, collapsing `B > 1` No-Decode waves to `nw = 1`.
(def (pre-wired-select-adaptive-stage-cap
       (dkv-mib : :fixnum) (budget-mib : :fixnum)
       (n-layers : :fixnum) (est-cap : :fixnum) (slice-bytes : :integer)
       min-sc: (min-sc : :fixnum := 16)
       max-sc: (max-sc #f)) => :fixnum
  (let* ((m-sc (if (fixnum? max-sc) (:- max-sc :fixnum) (if (< slice-bytes 2621440) 48 32)))
         (lo   (fxmax 8 min-sc))
         (hi   (fxmax lo m-sc))
         (t1-m (:- (pre-wired-pool-ceil-mib (* n-layers (fxmax 1 est-cap) slice-bytes)) :fixnum))
         (fits? (lambda (sc)
                  (let ((sm (:- (pre-wired-pool-ceil-mib (* sc slice-bytes)) :fixnum)))
                    (and (fx> sc 0)
                         (fx<= sm 128)
                         (fx<= (fx+ dkv-mib (fx+ t1-m sm)) budget-mib))))))
    (cond
      ((fits? hi) hi)
      ((fits? (fxquotient (fx+ lo hi) 2)) (fxquotient (fx+ lo hi) 2))
      (else lo))))

(defstruct pre-wired-split-up-staging
  (prog
   (n-layers         : :fixnum)
   (stage-cap        : :fixnum)
   (up-stride        : :integer)
   (layer-up-strides : :vector)
   (staging-mib      : :fixnum)
   (stage-up-buf     : :fixnum)
   (ind-table        : :t)
   (closed?          : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-split-up-staging)

(def (pre-wired-split-up-staging-create!
       prog (n-layers : :fixnum) (stage-cap : :fixnum) (max-up-stride : :integer))
  (if (<= max-up-stride 0)
    #f
    (let* ((sc   (fxmax 8 stage-cap))
           (up-b (* sc max-up-stride))
           (sbuf (gpu-prog-alloc-raw-buf! prog up-b 0))
           (smib (:- (pre-wired-pool-ceil-mib up-b) :fixnum)))
      (when (fx< sbuf 0)
        (error "pre-wired-split-up-staging-create!: failed to allocate up staging slab" sc max-up-stride))
      (make-pre-wired-split-up-staging
        prog n-layers sc max-up-stride (make-vector n-layers max-up-stride) smib sbuf #f #f))))

(def (pre-wired-split-up-staging-close! stg-up) => :void
  (when (and (pre-wired-split-up-staging? stg-up)
             (not (pre-wired-split-up-staging-closed? stg-up)))
    (set! (pre-wired-split-up-staging-closed? stg-up) #t)
    (let ((prog (pre-wired-split-up-staging-prog stg-up))
          (sbuf (pre-wired-split-up-staging-stage-up-buf stg-up))
          (ind  (pre-wired-split-up-staging-ind-table stg-up)))
      (when ind
        (expert-slab-split-ind-close! ind prog)
        (set! (pre-wired-split-up-staging-ind-table stg-up) #f))
      (when (and prog (fx>= sbuf 0))
        (gpu-prog-free-buf! prog sbuf)
        (set! (pre-wired-split-up-staging-stage-up-buf stg-up) -1))))
  (void))

(def (pre-wired-split-up-staging-set-layer-stride! stg-up (li : :fixnum) (up-st : :integer)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (let ((uv (pre-wired-split-up-staging-layer-up-strides stg-up)))
      (when (and (fx>= li 0) (fx< li (vector-length uv)))
        (vector-set! uv li up-st))))
  (void))

(def (pre-wired-split-up-staging-stage-chunk!
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (up-base-off : :integer)
       (li : :fixnum)
       (chunk-eids : :list)) => :void
  (let* ((prog (pre-wired-transient-staging-prog stg))
         (mi   (pre-wired-transient-staging-mmap-idx stg))
         (sup  (pre-wired-split-up-staging-stage-up-buf stg-up))
         (us   (pre-wired-split-up-staging-up-stride stg-up))
         (uv   (pre-wired-split-up-staging-layer-up-strides stg-up))
         (fus  (if (and (fx>= li 0) (fx< li (vector-length uv))) (vector-ref uv li) us)))
    (let ((ev? (pre-wired-transient-staging-evict-cold-mmap? stg)))
      (let lp ((xs chunk-eids) (s 0))
        (when (pair? xs)
          (let* ((e  (:- (car xs) :fixnum))
                 (rc (gpu-prog-copy-mmap-to-buf! prog mi (+ up-base-off (* e fus)) sup (* s us) fus ev?)))
            (when (not (fx= rc 0))
              (error "pre-wired-split-up-staging-stage-chunk!: up staging copy failed" e s rc))
            (lp (cdr xs) (fx+ s 1)))))))
  (void))

;; Non-blocking `MADV_WILLNEED` for split `ffn_up_exps` expert slice (`EF-11`, `0 B` wired delta).
(def (pre-wired-split-up-advise-expert!
       prog stg-up (up-path : :string) (up-base-off : :integer) (li : :fixnum) (eid : :fixnum)) => :void
  (when (and (pre-wired-split-up-staging? stg-up)
             (not (pre-wired-split-up-staging-closed? stg-up))
             (fx> (string-length up-path) 0)
             (fx>= eid 0))
    (let* ((uv  (pre-wired-split-up-staging-layer-up-strides stg-up))
           (fus (if (and (fx>= li 0) (fx< li (vector-length uv)))
                  (vector-ref uv li)
                  (pre-wired-split-up-staging-up-stride stg-up))))
      (when (> fus 0)
        (gpu-prog-advise-file-range! prog up-path (+ up-base-off (* eid fus)) fus))))
  (void))

;; Batch-parallel 3-tensor `MADV_WILLNEED` pre-advise (`QD = 1 -> QD = 12..32` NVMe overlap)
;; immediately before copying a multi-expert cold staging chunk into Tier-2 buffers.
(def (pre-wired-split-stage-chunk-with-preadvise!
       (stg : pre-wired-transient-staging)
       sup-opt
       (sp? : :boolean)
       (gu-path : :string) (gu-base-off : :integer)
       (up-path : :string) (up-base-off : :integer)
       (dn-path : :string) (dn-base-off : :integer)
       (li : :fixnum)
       (chunk-eids : :list)
       (completed-epoch : :fixnum)) => :s32vector
  (let ((cnt (length chunk-eids))
        (sc  (pre-wired-transient-staging-stage-cap stg)))
    (when (ect-moe-stage-chunk-preadvise? cnt sc)
      (let ((prog (pre-wired-transient-staging-prog stg))
            (fgs  (pre-wired-transient-layer-gu-stride stg li))
            (fds  (pre-wired-transient-layer-dn-stride stg li)))
        (for-each
          (lambda (e-raw)
            (let ((e (:- e-raw :fixnum)))
              (gpu-prog-advise-file-range! prog gu-path (+ gu-base-off (* e fgs)) fgs)
              (gpu-prog-advise-file-range! prog dn-path (+ dn-base-off (* e fds)) fds)
              (when (and sp? (pre-wired-split-up-staging? sup-opt))
                (pre-wired-split-up-advise-expert! prog sup-opt up-path up-base-off li e))))
          chunk-eids)))
    (let ((s (pre-wired-transient-stage-chunk!
               stg gu-base-off dn-base-off chunk-eids completed-epoch layer-idx: li)))
      (when (and sp? (pre-wired-split-up-staging? sup-opt))
        (pre-wired-split-up-staging-stage-chunk!
          stg (:- sup-opt pre-wired-split-up-staging) up-base-off li chunk-eids))
      s)))

(def (pre-wired-split-resolve-layer-psos prog (split-gu? : :boolean) (gu-type : :fixnum) (dn-type : :fixnum))
  (if (not split-gu?)
    (pre-wired-transient-resolve-layer-psos prog gu-type dn-type)
    (let ((gu-tag (case gu-type ((2) "q4_0") ((8) "q8_0") ((12) "q4_k") ((13) "q5_k") ((23) "iq4xs") (else #f)))
          (dn-tag (case dn-type ((2) "q4_0") ((6) "q5_0") ((8) "q8_0") ((12) "q4_k") ((13) "q5_k") ((14) "q6_k") (else #f))))
      (if (not (and gu-tag dn-tag))
        (values -1 -1 -1 -1 -1 -1)
        (values
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_split_4slice_" gu-tag) -1 0 0 0 0)
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_" dn-tag) -1 0 0 0 0)
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_split_4slice_batch_" gu-tag) -1 0 0 0 0)
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_batch_" dn-tag) -1 0 0 0 0)
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_split_4slice_grouped_" gu-tag) -1 0 0 0 0)
          (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_grouped_" dn-tag) -1 0 0 0 0))))))

(def (%resolve-split-arg
       (pool : pre-wired-pool-state) (li : :fixnum) (slot-wids : :s32vector)
       (stage-e2s : :t) (hdev : :fixnum) (str : :integer)
       (arg-slot : :fixnum) (eid : :fixnum))
  (let ((t1s (pre-wired-pool-lookup-slot pool li eid)))
    (if (fx>= t1s 0)
      (list arg-slot (bitwise-ior +dev-buf-weight+ (s32vector-ref slot-wids t1s)))
      (let ((t2s (if (s32vector? stage-e2s) (s32vector-ref (:- stage-e2s :s32vector) eid) -1)))
        (when (fx< t2s 0)
          (error "pre-wired-split-build-4args: expert absent from Tier-1 & Tier-2" li eid))
        (list arg-slot hdev (* t2s str))))))

;; Build buffer args 0..3 (`g0..g3`), 4..7 (`u0..u3`), plus `tail-args` (`<= 11` bufs <= 12).
(def (pre-wired-split-build-4args
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum)
       (slot-g-wids : :s32vector)
       (slot-u-wids : :s32vector)
       (stage-e2s : :t)
       (evec : :vector)
       (k-lo : :fixnum)
       (n-act : :fixnum)
       (tail-args : :list)) => :list
  (let* ((hdev-g (bitwise-ior +dev-buf-device+ (pre-wired-transient-staging-stage-gu-buf stg)))
         (str-g  (pre-wired-transient-staging-gu-stride stg))
         (hdev-u (bitwise-ior +dev-buf-device+ (pre-wired-split-up-staging-stage-up-buf stg-up)))
         (str-u  (pre-wired-split-up-staging-up-stride stg-up))
         (e0     (vector-ref evec k-lo)))
    (let u-lp ((j 3) (acc tail-args))
      (if (fx< j 0)
        (let g-lp ((i 3) (acc2 acc))
          (if (fx< i 0)
            acc2
            (let ((eid (if (fx< i n-act) (vector-ref evec (fx+ k-lo i)) e0)))
              (g-lp (fx- i 1)
                    (cons (%resolve-split-arg pool li slot-g-wids stage-e2s hdev-g str-g i eid) acc2)))))
        (let ((eid (if (fx< j n-act) (vector-ref evec (fx+ k-lo j)) e0)))
          (u-lp (fx- j 1)
                (cons (%resolve-split-arg pool li slot-u-wids stage-e2s hdev-u str-u (fx+ 4 j) eid) acc)))))))

;; Pack B=1 split Gate+Up (`ceil(K/4)` 4-slice dispatches) + 1 Down 8-slice dispatch.
;; Returns total MoE dispatch records packed (`2` or `3`).
(def (pre-wired-split-pack-b1-dispatches!
       (tape : :u8vector)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum) (H : :fixnum) (ff-e : :fixnum) (act : :fixnum)
       (pso-gu : :fixnum) (pso-dn : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t) (evec : :vector)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum)) => :fixnum
  (let* ((K     (vector-length evec))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4))
         (ri    0))
    (let lp ((k-lo 0))
      (when (fx< k-lo K)
        (let ((n-act (fxmin 4 (fx- K k-lo))))
          (pack-gpu-dispatch-256b!
            tape ri +dev-disp-tg+ pso-gu gx-gu n-act 1 32 1 1
            (pre-wired-split-build-4args
              pool stg stg-up li slot-g-wids slot-u-wids stage-e2s evec k-lo n-act
              (list (list 8 h-hm) (list 9 h-ma)))
            (list (list 10 H) (list 11 ff-e) (list 12 act) (list 13 k-lo)))
          (set! ri (fx+ ri 1))
          (lp (fx+ k-lo 4)))))
    (pack-gpu-dispatch-256b!
      tape ri +dev-disp-tg+ pso-dn gx-dn 1 1 256 1 1
      (pre-wired-transient-build-8args
        pool stg li slot-d-wids stage-e2s evec #f
        (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym)))
      (list (list 11 H) (list 12 ff-e) (list 13 K)))
    (fx+ ri 1)))

;; Pack B>1 split Gate+Up (`groups-4` × 4-slice batch) + Down (`groups-8` × 8-slice batch).
;; Returns total MoE dispatch records packed (`ng4 + ng8`).
(def (pre-wired-split-pack-batch-dispatches!
       prog (tape : :u8vector)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum) (B : :fixnum) (E : :fixnum) (K : :fixnum)
       (H : :fixnum) (ff-e : :fixnum) (act : :fixnum)
       (pso-gub : :fixnum) (pso-dnb : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t) (w-eids : :list) (ids-u32 : :u32vector)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (bks : :u32vector)
       (bk-id : :fixnum) (h-bks : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum)
       (wi : :fixnum)) => :fixnum
  (let* ((tot-p   (fx* B K))
         (gx-gu   (%ceil-div ff-e 4))
         (gx-dn   (%ceil-div H 4))
         (g4s     (pre-wired-transient-chunk-by-n w-eids 4))
         (g8s     (pre-wired-transient-chunk-by-n w-eids 8))
         (ng4     (length g4s))
         (ng8     (length g8s))
         (all-gs  (append g4s g8s)))
    (pre-wired-transient-pack-legacy-bks! all-gs ids-u32 tot-p E pstr-u32 gmap bks)
    (when (fx> (fx+ ng4 ng8) 0)
      (gpu-prog-write-u32! prog bk-id 0 bks (fx* (fx+ ng4 ng8) pstr-u32)))
    (let lp4 ((gs g4s) (gi 0))
      (when (pair? gs)
        (let* ((gv   (list->vector (car gs)))
               (boff (fx* gi pstr-u32 4)))
          (pack-gpu-dispatch-256b!
            tape gi +dev-disp-tg+ pso-gub gx-gu tot-p 1 32 1 1
            (pre-wired-split-build-4args
              pool stg stg-up li slot-g-wids slot-u-wids stage-e2s gv 0 (vector-length gv)
              (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks boff)))
            (list (list 11 H) (list 12 ff-e) (list 13 K) (list 14 act)))
          (lp4 (cdr gs) (fx+ gi 1)))))
    (let lp8 ((gs g8s) (gi 0))
      (when (pair? gs)
        (let* ((gv    (list->vector (car gs)))
               (boff  (fx* (fx+ ng4 gi) pstr-u32 4))
               (aflag (if (and (fx= wi 0) (fx= gi 0)) 0 1)))
          (pack-gpu-dispatch-256b!
            tape (fx+ ng4 gi) +dev-disp-tg+ pso-dnb gx-dn B 1 256 1 1
            (pre-wired-transient-build-8args
              pool stg li slot-d-wids stage-e2s gv #f
              (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym) (list 11 h-bks boff)))
            (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 aflag)))
          (lp8 (cdr gs) (fx+ gi 1)))))
    (fx+ ng4 ng8)))

;; Pack B>1 split Gate+Up (`groups-4` grouped) + Down (`groups-8` grouped) +
;; optional final `mg_moe_reduce_k_f32` (`MGS-2`: 12 bufs <= 12 ABI, 0 dead launches!).
;; Returns `(values total-moe-dispatches total-tiles)`.
(def (pre-wired-split-pack-grouped-dispatches!
       prog (ensure-tape! : :procedure) (tail-nd : :fixnum)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum) (B : :fixnum) (E : :fixnum) (K : :fixnum)
       (H : :fixnum) (ff-e : :fixnum) (act : :fixnum) (dn-type : :fixnum)
       (pso-gug : :fixnum) (pso-dng : :fixnum) (pso-redk : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t) (w-eids : :list) (ids-u32 : :u32vector)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (bks : :u32vector)
       (bk-id : :fixnum) (h-bks : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum) (h-ymp : :fixnum)
       (wi : :fixnum) (last? : :boolean))
  (let* ((tot-p  (fx* B K))
         (gx-gu  (%ceil-div ff-e 4))
         (gx-dn  (%ceil-div H 4))
         (gx-rd  (%ceil-div H 256))
         (dn-tg  (if (or (fx= dn-type +split-ggml-q4-k+)
                         (fx= dn-type +split-ggml-q5-k+)
                         (fx= dn-type +split-ggml-q6-k+))
                   32 64))
         (g4s    (pre-wired-transient-chunk-by-n w-eids 4))
         (g8s    (pre-wired-transient-chunk-by-n w-eids 8))
         (ng4    (length g4s))
         (all-gs (append g4s g8s)))
    (let-values (((tot-u32 nt-list tot-t)
                  (pre-wired-transient-pack-grouped-tiles!
                    all-gs ids-u32 tot-p E pstr-u32 gmap bks (fx= wi 0))))
      (gpu-prog-write-u32! prog bk-id 0 bks tot-u32)
      (let* ((act-n (let c ((ns nt-list) (a 0))
                      (if (null? ns) a (c (cdr ns) (if (fx> (car ns) 0) (fx+ a 1) a)))))
             (mnd   (fx+ act-n (if last? 1 0)))
             (tape  (ensure-tape! (fx+ mnd tail-nd))))
        (let lp ((gs all-gs) (ns nt-list) (gi 0) (ri 0))
          (when (pair? gs)
            (let ((nt (:- (car ns) :fixnum)))
              (if (fx<= nt 0)
                (lp (cdr gs) (cdr ns) (fx+ gi 1) ri)
                (let* ((gv   (list->vector (car gs)))
                       (moff (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                       (boff (fx+ moff (fx* pstr-u32 4))))
                  (if (fx< gi ng4)
                    (pack-gpu-dispatch-256b!
                      tape ri +dev-disp-tg+ pso-gug gx-gu nt 1 32 1 1
                      (pre-wired-split-build-4args
                        pool stg stg-up li slot-g-wids slot-u-wids stage-e2s gv 0 (vector-length gv)
                        (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks moff) (list 11 h-bks boff)))
                      (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 act)))
                    (pack-gpu-dispatch-256b!
                      tape ri +dev-disp-tg+ pso-dng gx-dn nt 1 dn-tg 1 1
                      (pre-wired-transient-build-8args
                        pool stg li slot-d-wids stage-e2s gv #f
                        (list (list 8 h-ma) (list 9 h-ymp) (list 10 h-bks moff) (list 11 h-bks boff)))
                      (list (list 12 H) (list 13 ff-e))))
                  (lp (cdr gs) (cdr ns) (fx+ gi 1) (fx+ ri 1)))))))
        (when last?
          (pack-gpu-dispatch-256b!
            tape act-n +dev-disp-tg+ pso-redk gx-rd B 1 256 1 1
            (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
            (list (list 4 H) (list 5 K))))
        (values mnd tot-t)))))

(def (pre-wired-split-attach-ind! stg-up prog nl E K cap lays rop mlo gtf dtf) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (let ((ind (expert-slab-split-ind-create! prog nl E K cap lays rop mlo gtf dtf)))
      (when ind (set! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) ind))))
  (void))

(def (pre-wired-split-sync-ind-unbind! stg-up prog (li : :fixnum) (slot : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-unbind! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li slot))
  (void))

(def (pre-wired-split-sync-ind-bind! stg-up prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (gwid : :fixnum) (uwid : :fixnum) (dwid : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-bind! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li slot eid gwid uwid dwid))
  (void))

(def (pre-wired-split-try-ind! stg-up prog enc lvec B os oe pos0 lm? akb rfq live-hot sub! . fns)
  (and (pre-wired-split-up-staging? stg-up)
       (apply expert-slab-split-ind-try-submit!
              (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))
              prog enc lvec B os oe pos0 lm? akb rfq live-hot sub! fns)))

(def (pre-wired-split-try-ind-b1! stg-up prog enc lvec os oe pos0 lm? akb rfq live-hot sub! . fns)
  (apply pre-wired-split-try-ind! stg-up prog enc lvec 1 os oe pos0 lm? akb rfq live-hot sub! fns))

(def (pre-wired-split-ind-batch-ready? stg-up) => :boolean
  (and (pre-wired-split-up-staging? stg-up)
       (expert-slab-split-ind-batch-ready?
         (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))))

(def (pre-wired-split-ind-stats stg-up) => :list
  (if (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-stats (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
    '()))
