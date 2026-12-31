;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Split-MoE Staging Struct, Dtype/Capacity Laws, Lifecycle, and Indirect
;;; Slab Table Bridge (`pre-wired-split-moe-core.ss`), split from
;;; `pre-wired-split-moe-ops.ss`.

(import (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-direct-nocache-vm-map-free?
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        "device-program.ss"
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
  %ceil-div
  split-gu-dtype-supported?
  split-dn-dtype-supported?
  pre-wired-ndb1-min-stage-cap
  pre-wired-select-adaptive-stage-cap
  pre-wired-select-overram-l2-stage-cap
  (struct-out pre-wired-split-up-staging)
  pre-wired-split-up-staging-create!
  pre-wired-split-up-staging-close!
  pre-wired-split-up-staging-set-layer-stride!
  pre-wired-split-up-staging-stage-chunk!
  pre-wired-split-up-advise-expert!
  pre-wired-split-attach-ind!
  pre-wired-split-attach-t2-ring!
  pre-wired-split-sync-ind-t2-unbind-slot!
  pre-wired-split-sync-ind-t2-bind-slot!
  pre-wired-split-sync-ind-unbind!
  pre-wired-split-sync-ind-bind!
  pre-wired-split-sync-ind-bind-u64!
  pre-wired-split-sync-ind-bind-surge-u64!
  pre-wired-split-sync-ind-unbind-eid!
  pre-wired-split-set-surge-cap-extra!
  pre-wired-split-set-q2-surge-cap-extra!
  pre-wired-split-try-ind!
  pre-wired-split-try-ind-b1!
  pre-wired-split-ind-batch-ready?
  pre-wired-split-t2-direct-ready?
  pre-wired-split-ind-batch-1cb-hits
  pre-wired-split-ind-batch-sb-compiles
  pre-wired-split-ind-sb-misses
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

;; Lean 4 `MGS-1` (`NDB-1`): exact 128 MiB Tier-2 staging minimum-slot bound.
(def (pre-wired-ndb1-min-stage-cap (slice-bytes : :integer)) => :fixnum
  (if (<= slice-bytes 0)
    48
    (let ((fit (:- (quotient 134217728 slice-bytes) :fixnum)))
      (fxmin 48 (fxmax 16 fit)))))

;; Lean 4 `NDB-1`/`NDB-2`: select largest shared Tier-2 staging capacity in `[min-sc .. max-sc]`.
(def (pre-wired-select-adaptive-stage-cap
       (dkv-mib : :fixnum) (budget-mib : :fixnum)
       (n-layers : :fixnum) (est-cap : :fixnum) (slice-bytes : :integer)
       min-sc: (min-sc : :fixnum := 16)
       max-sc: (max-sc #f)) => :fixnum
  (let* ((m-sc (if (fixnum? max-sc)
                 (:- max-sc :fixnum)
                 (if (<= slice-bytes 0)
                   48
                   (fxmin 64 (fxmax 32 (:- (quotient 134217728 slice-bytes) :fixnum))))))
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

;; Elastic GPU-Resident L2 Staging Ring Capacity for Deep Over-RAM Multi-Layer MoE.
(def (pre-wired-select-overram-l2-stage-cap
       (dkv-mib : :fixnum) (budget-mib : :fixnum)
       (n-layers : :fixnum) (est-cap : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (t1-slice-bytes : :integer) (stg-slice-bytes : :integer)
       min-sc: (min-sc : :fixnum := 16)) => :fixnum
  (let* ((base-sc (pre-wired-select-adaptive-stage-cap
                    dkv-mib budget-mib n-layers est-cap stg-slice-bytes min-sc: min-sc))
         (slack   (fx- budget-mib dkv-mib)))
    (if (or (fx>= est-cap n-experts)
            (fx< n-layers 16)
            (<= t1-slice-bytes 0)
            (<= stg-slice-bytes 0)
            (fx< slack 2048)
            (fx<= est-cap (fx+ top-k 10)))
      base-sc
      (let* ((wide?      (and (fx>= slack 6500)
                              (fx>= (fx* est-cap 2) n-experts)))
             (l2-mib-cap (if wide?
                           (fxmin 1152 (fxmax 128 (fxquotient slack 6)))
                           (fxmin 768  (fxmax 128 (fxquotient slack 8)))))
             (per-layer  (if wide? 12 8))
             (t1-trade   (if wide? 14 10))
             (max-by-mib (:- (quotient (* l2-mib-cap 1048576) stg-slice-bytes) :fixnum))
             (target-sc  (fxmin 512 (fxmax base-sc (fxmin (fx* n-layers per-layer) max-by-mib))))
             (t1-floor   (fxmax top-k (fx- est-cap t1-trade)))
             (t1-min-mib (:- (pre-wired-pool-ceil-mib (* n-layers t1-floor t1-slice-bytes)) :fixnum))
             (fits?      (lambda (sc)
                           (let ((sm (:- (pre-wired-pool-ceil-mib (* sc stg-slice-bytes)) :fixnum)))
                             (and (fx>= sc base-sc)
                                  (fx<= sm l2-mib-cap)
                                  (fx<= (fx+ dkv-mib (fx+ t1-min-mib sm)) budget-mib))))))
        (cond
          ((fits? target-sc) target-sc)
          ((fits? (fxquotient (fx+ base-sc target-sc) 2))
           (fxquotient (fx+ base-sc target-sc) 2))
          (else base-sc))))))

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
    (let* ((cnt     (length chunk-eids))
           (ev?     (or (fx> cnt 8)
                        (pre-wired-transient-staging-cold-dontneed? stg)))
           (direct? (actor-staging-direct-nocache-vm-map-free? ev? #t)))
      (if (and direct? (fx> cnt 0))
        (let* ((st-sz  +actor-staging-nvme-stripe-bytes+)
               (nu     (actor-staging-stripe-count fus st-sz))
               (tks    (make-s32vector (fxmax 1 (fx* cnt nu)) -1))
               (n-tks  0))
          (let lp ((xs chunk-eids) (s 0))
            (when (pair? xs)
              (let ((e (:- (car xs) :fixnum)))
                (set! n-tks
                  (gpu-prog-copy-mmap-stripes-async!
                    prog mi (+ up-base-off (* e fus)) sup (* s us) fus tks n-tks st-sz))
                (lp (cdr xs) (fx+ s 1)))))
          (when (fx> n-tks 0)
            (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
              (when (not (fx= arc 0))
                (error "pre-wired-split-up-staging-stage-chunk!: async up staging failed" li n-tks arc)))))
        (let lp ((xs chunk-eids) (s 0))
          (when (pair? xs)
            (let* ((e  (:- (car xs) :fixnum))
                   (rc (gpu-prog-copy-mmap-to-buf! prog mi (+ up-base-off (* e fus)) sup (* s us) fus ev?)))
              (when (not (fx= rc 0))
                (error "pre-wired-split-up-staging-stage-chunk!: up staging copy failed" e s rc))
              (lp (cdr xs) (fx+ s 1))))))))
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

(def (pre-wired-split-attach-ind! stg-up prog nl E K cap lays rop mlo gtf dtf) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (let ((ind (expert-slab-split-ind-create! prog nl E K cap lays rop mlo gtf dtf)))
      (when ind (set! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) ind))))
  (void))

(def (pre-wired-split-attach-t2-ring! stg-up prog stg) => :boolean
  (and (pre-wired-split-up-staging? stg-up)
       (pre-wired-transient-staging? stg)
       (let ((su (:- stg-up pre-wired-split-up-staging))
             (st (:- stg pre-wired-transient-staging)))
         (expert-slab-split-ind-attach-t2-ring!
           (pre-wired-split-up-staging-ind-table su) prog
           (pre-wired-transient-staging-stage-cap st)
           (pre-wired-transient-staging-stage-gu-buf st)
           (pre-wired-split-up-staging-stage-up-buf su)
           (pre-wired-transient-staging-stage-dn-buf st)
           (pre-wired-transient-staging-gu-stride st)
           (pre-wired-split-up-staging-up-stride su)
           (pre-wired-transient-staging-dn-stride st)))))

(def (pre-wired-split-sync-ind-t2-unbind-slot!
       stg-up prog pool (s : :fixnum) (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-t2-unbind-slot!
      (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))
      prog pool s surge-lookup-fn q2-restore-fn))
  (void))

(def (pre-wired-split-sync-ind-t2-bind-slot!
       stg-up prog pool (s : :fixnum) (li : :fixnum) (eid : :fixnum)
       (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-t2-bind-slot!
      (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))
      prog pool s li eid surge-lookup-fn q2-restore-fn))
  (void))

(def (pre-wired-split-sync-ind-unbind! stg-up prog (li : :fixnum) (slot : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-unbind! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li slot))
  (void))

(def (pre-wired-split-sync-ind-bind! stg-up prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (gwid : :fixnum) (uwid : :fixnum) (dwid : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-bind! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li slot eid gwid uwid dwid))
  (void))

(def (pre-wired-split-sync-ind-bind-u64! stg-up prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (ga : :integer) (ua : :integer) (da : :integer)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-bind-u64! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li slot eid ga ua da))
  (void))

(def (pre-wired-split-sync-ind-bind-surge-u64! stg-up prog (li : :fixnum) (eid : :fixnum) (ga : :integer) (ua : :integer) (da : :integer)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-bind-surge-u64! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li eid ga ua da))
  (void))

(def (pre-wired-split-sync-ind-unbind-eid! stg-up prog (li : :fixnum) (eid : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sync-unbind-eid! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) prog li eid))
  (void))

(def (pre-wired-split-set-surge-cap-extra! stg-up (extra : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-set-surge-cap-extra! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) extra))
  (void))

(def (pre-wired-split-set-q2-surge-cap-extra! stg-up (extra : :fixnum)) => :void
  (when (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-set-q2-surge-cap-extra! (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)) extra))
  (void))

(def (pre-wired-split-try-ind! stg-up prog enc lvec B os oe pos0 lm? akb rfq live-hot live-h-mbits sub! . fns)
  (and (pre-wired-split-up-staging? stg-up)
       (apply expert-slab-split-ind-try-submit!
              (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))
              prog enc lvec B os oe pos0 lm? akb rfq live-hot live-h-mbits sub! fns)))

(def (pre-wired-split-try-ind-b1! stg-up prog enc lvec os oe pos0 lm? akb rfq live-hot live-h-mbits sub! . fns)
  (apply pre-wired-split-try-ind! stg-up prog enc lvec 1 os oe pos0 lm? akb rfq live-hot live-h-mbits sub! fns))

(def (pre-wired-split-ind-batch-ready? stg-up) => :boolean
  (and (pre-wired-split-up-staging? stg-up)
       (expert-slab-split-ind-batch-ready?
         (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))))

(def (pre-wired-split-t2-direct-ready? stg-up) => :boolean
  (if (pre-wired-split-up-staging? stg-up)
    (let ((ind (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))))
      (if (and (expert-slab-split-ind-table? ind)
               (expert-slab-split-ind-table-t2-ready? (:- ind expert-slab-split-ind-table)))
        #t #f))
    #f))

(def (pre-wired-split-ind-batch-1cb-hits stg-up) => :fixnum
  (if (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-batch-1cb-hits
      (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
    0))

(def (pre-wired-split-ind-batch-sb-compiles stg-up) => :fixnum
  (if (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-batch-sb-compiles
      (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
    0))

(def (pre-wired-split-ind-sb-misses stg-up) => :fixnum
  (if (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-sb-misses
      (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
    0))

(def (pre-wired-split-ind-stats stg-up) => :list
  (if (pre-wired-split-up-staging? stg-up)
    (expert-slab-split-ind-stats (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
    '()))
