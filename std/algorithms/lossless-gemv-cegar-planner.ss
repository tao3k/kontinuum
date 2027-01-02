;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Lossless (`0-ULP`) Quantized GEMV
;;; Alignment, Bijective SoA Repacking, O(E log E) Page-Order Expert Coalescing,
;;; Cauchy-Schwarz Spherical-Cone Pruning & Online CEGAR Surgical Refinement
;;; (`std/algorithms/lossless-gemv-cegar-planner.ss`).
;;;
;;; Formal Feature Name:        `lossless-gemv-cegar-planner`
;;; Formal Implementation Name: `zero-ulp-soa-coalescing-cone-cegar`
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO runtime imports, 100% hardware-agnostic.
;;;   - Uses native `subu8vector-move!` for bijective Q6_K/IQ4_XS SoA repacking
;;;     and O(E log E) merge sort for ascending virtual-page MoE coalescing.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +q6k-raw-sb-bytes+
  +q6k-soa-sb-bytes+
  +iq4xs-raw-sb-bytes+
  +iq4xs-soa-sb-bytes+
  +router-epilogue-sram-limit-bytes+
  (struct-out alignment-plan)
  (struct-out moe-micro-bucket)
  (struct-out coalesced-wave-plan)
  (struct-out spherical-cone-index)
  (struct-out cone-prune-result)
  (struct-out cegar-surgical-plan)
  select-quant-alignment-mode
  repack-q6k-to-soa
  unpack-q6k-from-soa
  repack-iq4xs-to-soa
  unpack-iq4xs-from-soa
  router-epilogue-sram-bytes
  classify-micro-bucket-kind
  coalesce-wave-experts-page-order
  build-spherical-cone-index
  prune-lmhead-cones-cauchy-schwarz
  plan-cegar-surgical-refinement
  LosslessGemvCegarPlanner.)

(def +q6k-raw-sb-bytes+ 210)
(def +q6k-soa-sb-bytes+ 224)
(def +iq4xs-raw-sb-bytes+ 136)
(def +iq4xs-soa-sb-bytes+ 144)
(def +router-epilogue-sram-limit-bytes+ 16384)

(defstruct alignment-plan
  ((dtype           : :symbol)
   (mode            : :symbol)   ;; 'zc-funnel-shift | 'hot-tier-soa
   (raw-sb-bytes    : :fixnum)
   (active-sb-bytes : :fixnum)
   (anon-bytes      : :fixnum)
   (burst-q4-lanes  : :fixnum)
   (tg-sram-bytes   : :fixnum)
   (zero-ulp-exact? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#alignment-plan)

(defstruct moe-micro-bucket
  ((expert-id    : :fixnum)
   (page-addr    : :fixnum)
   (bucket-kind  : :symbol)      ;; 'm1 | 'm2 | 'm4 | 'm8 | 'amx16
   (slot-count   : :fixnum)
   (token-slots  : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#moe-micro-bucket)

(defstruct coalesced-wave-plan
  ((wave-tokens           : :fixnum)
   (top-k                 : :fixnum)
   (total-pairs           : :fixnum)
   (unique-active-experts : :fixnum)
   (dram-reads-saved      : :fixnum)
   (page-order-monotonic? : :boolean)
   (buckets               : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#coalesced-wave-plan)

(defstruct spherical-cone-index
  ((n-cones       : :fixnum)
   (rows-per-cone : :fixnum)
   (hidden-dim    : :fixnum)
   (centroids     : :f32vector)  ;; n-cones * hidden-dim
   (radii         : :f32vector)  ;; n-cones
   (round-eps     : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#spherical-cone-index)

(defstruct cone-prune-result
  ((n-cones          : :fixnum)
   (active-cones     : :fixnum)
   (pruned-cones     : :fixnum)
   (active-mask      : :u32vector)
   (dram-saved-ratio : :flonum)
   (seed-tau         : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cone-prune-result)

(defstruct cegar-surgical-plan
  ((full-wave-b       : :fixnum)
   (dirty-mask        : :fixnum)
   (dirty-slots       : :list)
   (dirty-count       : :fixnum)
   (clean-count       : :fixnum)
   (exit-layer        : :fixnum)
   (total-layers      : :fixnum)
   (tail-layers       : :fixnum)
   (prefix-recomp     : :fixnum)  ;; strictly 0
   (gemv-bucket-kind  : :symbol)  ;; 'm1 | 'm2 | 'm4 | 'm8 | 'amx16
   (tail-slot-ratio   : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cegar-surgical-plan)

;;; =========================================================================
;;; 1. Alignment Policy: Cold Zero-Copy Funnel-Shift vs Hot-Tier 128B SoA
;;; =========================================================================

(def (select-quant-alignment-mode (dtype : :symbol)
                                  (tensor-bytes : :fixnum)
                                  (hot-tier? : :boolean)
                                  (cbf-soa-headroom-bytes : :fixnum)) => alignment-plan
  (let* ((is-q6k?  (eq? dtype 'q6_k))
         (is-iq4?  (eq? dtype 'iq4_xs))
         (_        (unless (or is-q6k? is-iq4?)
                     (error "Unsupported alignment dtype (expected q6_k or iq4_xs)" dtype)))
         (raw-sb   (if is-q6k? +q6k-raw-sb-bytes+ +iq4xs-raw-sb-bytes+))
         (soa-sb   (if is-q6k? +q6k-soa-sb-bytes+ +iq4xs-soa-sb-bytes+))
         (n-sb     (fxquotient tensor-bytes raw-sb))
         (soa-tot  (fx* n-sb soa-sb))
         (use-soa? (and hot-tier?
                        (fx> tensor-bytes 0)
                        (fx= (fxmodulo tensor-bytes raw-sb) 0)
                        (fx<= soa-tot cbf-soa-headroom-bytes))))
    (if use-soa?
      (make-alignment-plan dtype 'hot-tier-soa raw-sb soa-sb soa-tot
                           (if is-q6k? 28 32)
                           (if is-q6k? 1792 0)
                           #t)
      (make-alignment-plan dtype 'zc-funnel-shift raw-sb raw-sb 0
                           (if is-q6k? 28 18)
                           (if is-q6k? 1792 1152)
                           #t))))

;;; =========================================================================
;;; 2. Exact Bijective Lossless Q6_K (210B <-> 224B) & IQ4_XS (136B <-> 144B)
;;;    (Accelerated via Gambit native `subu8vector-move!` bulk memcpy)
;;; =========================================================================

(def (repack-q6k-to-soa (raw : :u8vector)) => :u8vector
  (let ((n (##u8vector-length raw)))
    (unless (fx= (fxmodulo n +q6k-raw-sb-bytes+) 0)
      (error "Q6_K buffer length must be a multiple of 210 bytes" n))
    (let* ((nsb (fxquotient n +q6k-raw-sb-bytes+))
           (out (make-u8vector (fx* nsb +q6k-soa-sb-bytes+) 0)))
      (let lp ((b 0) (ro 0) (so 0))
        (when (fx< b nsb)
          (subu8vector-move! raw ro (fx+ ro +q6k-raw-sb-bytes+) out so)
          (lp (fx+ b 1)
              (fx+ ro +q6k-raw-sb-bytes+)
              (fx+ so +q6k-soa-sb-bytes+))))
      out)))

(def (unpack-q6k-from-soa (soa : :u8vector)) => :u8vector
  (let ((n (##u8vector-length soa)))
    (unless (fx= (fxmodulo n +q6k-soa-sb-bytes+) 0)
      (error "Q6_K SoA buffer length must be a multiple of 224 bytes" n))
    (let* ((nsb (fxquotient n +q6k-soa-sb-bytes+))
           (out (make-u8vector (fx* nsb +q6k-raw-sb-bytes+) 0)))
      (let lp ((b 0) (ro 0) (so 0))
        (when (fx< b nsb)
          (subu8vector-move! soa so (fx+ so +q6k-raw-sb-bytes+) out ro)
          (lp (fx+ b 1)
              (fx+ ro +q6k-raw-sb-bytes+)
              (fx+ so +q6k-soa-sb-bytes+))))
      out)))

(def (repack-iq4xs-to-soa (raw : :u8vector)) => :u8vector
  ;; Raw IQ4_XS (136 B): [d:2, sh:2, sl:4, qs:128]
  ;; SoA IQ4_XS (144 B): [qs:128 (128B aligned!), d:2, sh:2, sl:4, pad:8]
  (let ((n (##u8vector-length raw)))
    (unless (fx= (fxmodulo n +iq4xs-raw-sb-bytes+) 0)
      (error "IQ4_XS buffer length must be a multiple of 136 bytes" n))
    (let* ((nsb (fxquotient n +iq4xs-raw-sb-bytes+))
           (out (make-u8vector (fx* nsb +iq4xs-soa-sb-bytes+) 0)))
      (let lp ((b 0) (ro 0) (so 0))
        (when (fx< b nsb)
          (subu8vector-move! raw (fx+ ro 8) (fx+ ro 136) out so)
          (subu8vector-move! raw ro (fx+ ro 8) out (fx+ so 128))
          (lp (fx+ b 1)
              (fx+ ro +iq4xs-raw-sb-bytes+)
              (fx+ so +iq4xs-soa-sb-bytes+))))
      out)))

(def (unpack-iq4xs-from-soa (soa : :u8vector)) => :u8vector
  (let ((n (##u8vector-length soa)))
    (unless (fx= (fxmodulo n +iq4xs-soa-sb-bytes+) 0)
      (error "IQ4_XS SoA buffer length must be a multiple of 144 bytes" n))
    (let* ((nsb (fxquotient n +iq4xs-soa-sb-bytes+))
           (out (make-u8vector (fx* nsb +iq4xs-raw-sb-bytes+) 0)))
      (let lp ((b 0) (ro 0) (so 0))
        (when (fx< b nsb)
          (subu8vector-move! soa (fx+ so 128) (fx+ so 136) out ro)
          (subu8vector-move! soa so (fx+ so 128) out (fx+ ro 8))
          (lp (fx+ b 1)
              (fx+ ro +iq4xs-raw-sb-bytes+)
              (fx+ so +iq4xs-soa-sb-bytes+))))
      out)))

;;; =========================================================================
;;; 3. Cross-Op Router Epilogue SRAM Budget Check (`<= 16 KiB` TG SRAM)
;;; =========================================================================

(def (router-epilogue-sram-bytes (hidden-dim : :fixnum) (n-experts : :fixnum)) => :fixnum
  ;; `tg_h[H]` (FP32) + `tg_logits[E]` (FP32) + `tg_red[8]` (FP32)
  (fx* 4 (fx+ hidden-dim (fx+ n-experts 8))))

;;; =========================================================================
;;; 4. 1-Pass Intra-Wave MoE Expert Coalescing + O(E log E) Ascending Page Sort
;;; =========================================================================

(def (classify-micro-bucket-kind (slot-count : :fixnum)) => :symbol
  (cond
    ((fx<= slot-count 1) 'm1)
    ((fx<= slot-count 2) 'm2)
    ((fx<= slot-count 4) 'm4)
    ((fx<= slot-count 8) 'm8)
    (else                'amx16)))

(def (%bucket-less? (a : moe-micro-bucket) (b : moe-micro-bucket)) => :boolean
  (let ((pa (moe-micro-bucket-page-addr a))
        (pb (moe-micro-bucket-page-addr b)))
    (or (fx< pa pb)
        (and (fx= pa pb)
             (fx< (moe-micro-bucket-expert-id a)
                  (moe-micro-bucket-expert-id b))))))

(def (%merge-sorted-buckets (xs : :list) (ys : :list)) => :list
  (let lp ((a xs) (b ys) (acc '()))
    (cond
     ((null? a) (append (reverse acc) b))
     ((null? b) (append (reverse acc) a))
     ((%bucket-less? (car a) (car b))
      (lp (cdr a) b (cons (car a) acc)))
     (else
      (lp a (cdr b) (cons (car b) acc))))))

(def (%merge-sort-buckets (bs : :list)) => :list
  (if (or (null? bs) (null? (cdr bs)))
    bs
    (let split ((slow bs) (fast (cdr bs)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (let ((r (cdr slow))
              (l (reverse (cons (car slow) left))))
          (%merge-sorted-buckets (%merge-sort-buckets l)
                                 (%merge-sort-buckets r)))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

(def (%buckets-page-monotonic? (bs : :list)) => :boolean
  (if (or (null? bs) (null? (cdr bs)))
    #t
    (let lp ((prev (car bs)) (rem (cdr bs))) => :boolean
      (if (null? rem)
        #t
        (let ((cur (car rem)))
          (if (fx<= (moe-micro-bucket-page-addr prev)
                    (moe-micro-bucket-page-addr cur))
            (lp cur (cdr rem))
            #f))))))

(def (coalesce-wave-experts-page-order (wave-tokens : :fixnum)
                                       (top-k : :fixnum)
                                       (expert-ids : :u32vector)
                                       (expert-page-addrs : :u32vector)) => coalesced-wave-plan
  ;; Aggregates all `(tok, slot) -> expert_id` into unique per-expert buckets
  ;; sorted in O(E log E) by ascending virtual page offset (tie-broken by expert-id),
  ;; guaranteeing every active expert is read from DRAM STRICTLY ONCE per wave.
  (let* ((total   (fx* wave-tokens top-k))
         (tbl     (make-hash-table-eq))
         (paddr-n (##u32vector-length expert-page-addrs)))
    (let lp ((i 0))
      (when (fx< i total)
        (let* ((eid  (##u32vector-ref expert-ids i))
               (tok  (fxquotient i top-k))
               (slot (fxmodulo i top-k))
               (cur  (or (hash-get tbl eid) '())))
          (hash-put! tbl eid (cons (cons tok slot) cur)))
        (lp (fx+ i 1))))
    (let* ((unsorted
             (let klp ((eids (hash-keys tbl)) (acc '()))
               (if (null? eids)
                 acc
                 (let* ((eid   (car eids))
                        (slots (reverse (hash-get tbl eid)))
                        (cnt   (length slots))
                        (paddr (if (fx< eid paddr-n)
                                 (##u32vector-ref expert-page-addrs eid)
                                 eid))
                        (bkt   (make-moe-micro-bucket eid paddr
                                                      (classify-micro-bucket-kind cnt)
                                                      cnt slots)))
                   (klp (cdr eids) (cons bkt acc))))))
           (sorted (%merge-sort-buckets unsorted))
           (n-uniq (length sorted)))
      (make-coalesced-wave-plan
        wave-tokens
        top-k
        total
        n-uniq
        (fx- total n-uniq)
        (%buckets-page-monotonic? sorted)
        sorted))))

;;; =========================================================================
;;; 5. Mathematically Lossless (`0-ULP`) Cauchy-Schwarz Spherical Cone LM-Head
;;; =========================================================================

(def (build-spherical-cone-index (weights-f32 : :f32vector)
                                 (vocab-size : :fixnum)
                                 (hidden-dim : :fixnum)
                                 (n-cones : :fixnum)
                                 (round-eps : :flonum := 0.001)) => spherical-cone-index
  (let* ((rpc   (fxquotient (fx+ vocab-size (fx- n-cones 1)) n-cones))
         (cents (make-f32vector (fx* n-cones hidden-dim) 0.0))
         (rads  (make-f32vector n-cones 0.0)))
    (let clp ((c 0))
      (when (fx< c n-cones)
        (let* ((r-start (fx* c rpc))
               (r-end   (fxmin vocab-size (fx+ r-start rpc)))
               (cnt     (fx- r-end r-start))
               (c-off   (fx* c hidden-dim)))
          (when (fx> cnt 0)
            (let ((inv-cnt (fl/ 1.0 (fixnum->flonum cnt))))
              ;; 1. Exact centroid mu_c = (1/|c|) sum_{v in c} w_v
              (let dclp ((d 0))
                (when (fx< d hidden-dim)
                  (let rlp ((r r-start) (s 0.0))
                    (if (fx>= r r-end)
                      (##f32vector-set! cents (fx+ c-off d) (fl* s inv-cnt))
                      (rlp (fx+ r 1)
                           (fl+ s (##f32vector-ref weights-f32 (fx+ (fx* r hidden-dim) d))))))
                  (dclp (fx+ d 1))))
              ;; 2. Exact maximum Euclidean radius R_c = max_{v in c} ||w_v - mu_c||_2
              (let rlp ((r r-start) (max-r 0.0))
                (if (fx>= r r-end)
                  (##f32vector-set! rads c max-r)
                  (let* ((w-off (fx* r hidden-dim))
                         (dsq
                           (let dlp ((d 0) (acc 0.0))
                             (if (fx>= d hidden-dim)
                               acc
                               (let ((diff (fl- (##f32vector-ref weights-f32 (fx+ w-off d))
                                                (##f32vector-ref cents (fx+ c-off d)))))
                                 (dlp (fx+ d 1) (fl+ acc (fl* diff diff)))))))
                         (rad (flsqrt dsq)))
                    (rlp (fx+ r 1) (if (fl> rad max-r) rad max-r))))))))
        (clp (fx+ c 1))))
    (make-spherical-cone-index n-cones rpc hidden-dim cents rads round-eps)))

(def (%dot-f32 (a : :f32vector) (aoff : :fixnum)
               (b : :f32vector) (boff : :fixnum) (n : :fixnum)) => :flonum
  (let lp ((i 0) (s 0.0))
    (if (fx>= i n)
      s
      (lp (fx+ i 1)
          (fl+ s (fl* (##f32vector-ref a (fx+ aoff i))
                      (##f32vector-ref b (fx+ boff i))))))))

(def (prune-lmhead-cones-cauchy-schwarz (idx : spherical-cone-index)
                                        (h-wave : :f32vector)
                                        (wave-b : :fixnum)
                                        (tau-wave : :f32vector)) => cone-prune-result
  ;; Exact Cauchy-Schwarz guard:
  ;;   Cone c is active iff EXISTS b in [0..B-1] s.t.
  ;;     <h_b, mu_c> + ||h_b||_2 * R_c + round_eps >= tau_b
  (using (ci idx :- spherical-cone-index)
    (let* ((nc      ci.n-cones)
           (hd      ci.hidden-dim)
           (cents   ci.centroids)
           (rads    ci.radii)
           (eps     ci.round-eps)
           (mask    (make-u32vector nc 0))
           (hnorms  (make-f32vector wave-b 0.0))
           (active  0)
           (min-tau (##f32vector-ref tau-wave 0)))
      (let blp ((b 0))
        (when (fx< b wave-b)
          (let* ((off (fx* b hd))
                 (nsq (%dot-f32 h-wave off h-wave off hd))
                 (tb  (##f32vector-ref tau-wave b)))
            (##f32vector-set! hnorms b (flsqrt nsq))
            (when (fl< tb min-tau) (set! min-tau tb)))
          (blp (fx+ b 1))))
      (let clp ((c 0))
        (when (fx< c nc)
          (let ((coff (fx* c hd))
                (rad  (##f32vector-ref rads c)))
            (let blp ((b 0))
              (when (fx< b wave-b)
                (let* ((dot-mu (%dot-f32 h-wave (fx* b hd) cents coff hd))
                       (ub     (fl+ (fl+ dot-mu (fl* (##f32vector-ref hnorms b) rad)) eps)))
                  (if (fl>= ub (##f32vector-ref tau-wave b))
                    (begin
                      (##u32vector-set! mask c 1)
                      (set! active (fx+ active 1)))
                    (blp (fx+ b 1)))))))
          (clp (fx+ c 1))))
      (let* ((pruned (fx- nc active))
             (saved  (if (fx> nc 0)
                       (fl/ (fixnum->flonum pruned) (fixnum->flonum nc))
                       0.0)))
        (make-cone-prune-result nc active pruned mask saved min-tau)))))

;;; =========================================================================
;;; 6. Online CEGAR x 1-Pass Small-Batch GEMV Surgical Plan
;;; =========================================================================

(def (plan-cegar-surgical-refinement (full-wave-b : :fixnum)
                                     (dirty-mask : :fixnum)
                                     (exit-layer : :fixnum)
                                     (total-layers : :fixnum)) => cegar-surgical-plan
  (let* ((slots
           (let lp ((b 0) (acc '()))
             (if (fx>= b full-wave-b)
               (reverse acc)
               (if (not (fx= (fxand (fxarithmetic-shift-right dirty-mask b) 1) 0))
                 (lp (fx+ b 1) (cons b acc))
                 (lp (fx+ b 1) acc)))))
         (dc    (length slots))
         (cc    (fx- full-wave-b dc))
         (tlay  (fxmax 0 (fx- total-layers exit-layer)))
         (ratio (if (fx> full-wave-b 0)
                  (fl/ (fixnum->flonum dc) (fixnum->flonum full-wave-b))
                  0.0)))
    (make-cegar-surgical-plan
      full-wave-b
      dirty-mask
      slots
      dc
      cc
      exit-layer
      total-layers
      tlay
      0 ;; prefix_recomp == 0L
      (classify-micro-bucket-kind dc)
      ratio)))

;;; =========================================================================
;;; 7. Genuine POO Prototype (`Std.Algorithms` Engine)
;;; =========================================================================

(.def (LosslessGemvCegarPlanner. self [AlgorithmEngineBase.])
  feature-name:        'lossless-gemv-cegar-planner
  implementation-name: 'zero-ulp-soa-coalescing-cone-cegar
  role:                'pure-scheme-lossless-gemv-and-cegar-planner
  policy-bits:         0
  zero-ffi-imports?:   #t
  .select-alignment:        select-quant-alignment-mode
  .repack-q6k-soa:          repack-q6k-to-soa
  .unpack-q6k-soa:          unpack-q6k-from-soa
  .repack-iq4xs-soa:        repack-iq4xs-to-soa
  .unpack-iq4xs-soa:        unpack-iq4xs-from-soa
  .router-sram-bytes:       router-epilogue-sram-bytes
  .coalesce-wave-experts:   coalesce-wave-experts-page-order
  .build-cone-index:        build-spherical-cone-index
  .prune-lmhead-cones:      prune-lmhead-cones-cauchy-schwarz
  .plan-cegar-refinement:   plan-cegar-surgical-refinement)
