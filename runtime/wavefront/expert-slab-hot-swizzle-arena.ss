;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-swizzle-arena
;;;
;;; Adaptive Budget-Gated Top-K Hot-Expert `Q4_0_GPU` `128 B`-Aligned Swizzle
;;; Arena (`runtime/wavefront/expert-slab-hot-swizzle-arena.ss`).
;;;
;;; Attaches cleanly to `expert-slab-coal-ind-state` via an external concurrent
;;; table (`ZERO` struct ABI changes!), allocates strictly within the Lean-proved
;;; `adaptive-hot-expert-swizzle-slots-per-layer` UMA headroom envelope (`0 B` on
;;; `Over-RAM`, `LUMI`, OS pressure, or swapouts), packs the hottest observed
;;; experts per layer losslessly (`0-ULP`) on GPU via `mg_pack_moe_expert_q4gpu`,
;;; and strictly enforces pack-fence BEFORE publishing `swiz_e2addr` pointers.
;;;
;;; Strictly ZERO C/FFI, ZERO model/RAM hardcodes, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/adaptive-swizzle-and-wave-confidence-policy
                 adaptive-hot-expert-swizzle-slots-per-layer
                 swizzle-wks-hot-moe-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy
                 quiescent-swizzle-refresh-admissible?)
        "device-program.ss")

(export
  (struct-out expert-slab-hot-swizzle-arena)
  expert-slab-hot-swizzle-arena-for-coal
  expert-slab-hot-swizzle-arena-attach!
  expert-slab-hot-swizzle-arena-observe-top-ids!
  expert-slab-hot-swizzle-arena-pack-top-k!
  expert-slab-hot-swizzle-arena-quiescent-refresh-admissible?
  expert-slab-hot-swizzle-arena-close!
  expert-slab-hot-swizzle-arena-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +coal-swizzle-arenas+ (make-concurrent-table 16 eq? eq?-hash))
(def +swizzle-last-refresh-obs+ (make-concurrent-table 16 eq? eq?-hash))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))

(defstruct expert-slab-hot-swizzle-arena
  (prog
   (nl                : :fixnum)
   (E                 : :fixnum)
   (H                 : :fixnum)
   (ff-e              : :fixnum)
   (k-slots           : :fixnum)
   (gu-exp-tiles      : :fixnum)
   (dn-exp-tiles      : :fixnum)
   (gu-exp-bytes      : :integer)
   (dn-exp-bytes      : :integer)
   (swiz-e2addr-gu-v  : :s32vector)
   (swiz-e2addr-dn-v  : :s32vector)
   (gu-arena-bufs     : :s32vector)
   (dn-arena-bufs     : :s32vector)
   (slot-eids-buf     : :fixnum)
   (pso-pack          : :fixnum)
   (pso-gu-f16        : :fixnum)
   (pso-gu-f32        : :fixnum)
   (pso-dn-f16        : :fixnum)
   (pso-dn-f32        : :fixnum)
   (hist-vec          : :vector)
   (obs-total         : :fixnum)
   (populated?        : :boolean)
   (pack-count        : :fixnum)
   (pack-ms           : :flonum)
   (pack-bytes        : :integer)
   (closed?           : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-hot-swizzle-arena)

(def (expert-slab-hot-swizzle-arena-for-coal coal-st)
  (and coal-st
       (let ((a (concurrent-table-ref +coal-swizzle-arenas+ coal-st #f)))
         (and (expert-slab-hot-swizzle-arena? a)
              (not (expert-slab-hot-swizzle-arena-closed? (:- a expert-slab-hot-swizzle-arena)))
              a))))

(def (%read-buf-gpu-addr64 prog (scratch-e2-bid : :fixnum) (target-dev-bid : :fixnum)) => :integer
  (let ((rc (gpu-prog-write-handle-gpu-addr! prog scratch-e2-bid 0 (%h-dev target-dev-bid))))
    (if (not (and (fixnum? rc) (fx= rc 0)))
      0
      (let ((tmp2 (make-u32vector 2 0)))
        (gpu-prog-read-u32! prog scratch-e2-bid 0 tmp2 2)
        (+ (u32vector-ref tmp2 0) (* (u32vector-ref tmp2 1) 4294967296))))))

(def (%resolve-share-pct) => :fixnum
  (let ((e (getenv "KONTINUUM_HOT_MOE_SWIZZLE_SHARE_PCT" #f)))
    (if (string? e)
      (let ((n (string->number e)))
        (if (and (fixnum? n) (fx>= (:- n :fixnum) 0) (fx<= (:- n :fixnum) 60))
          (:- n :fixnum)
          12))
      12)))

;; Attach adaptive UMA-budget-gated Top-K Hot-Expert `Q4_0_GPU` Swizzle Arena to `coal-st`.
;; Returns `#f` (`0 B` allocated) on `Over-RAM`, OS pressure, swapouts, non-`Q4_0`, or env opt-out.
(def (expert-slab-hot-swizzle-arena-attach!
       coal-st prog (nl : :fixnum) (E : :fixnum) (H : :fixnum) (ff-e : :fixnum)
       (gu-type : :fixnum) (dn-type : :fixnum) (res-zm? : :boolean))
  (let ((env-sw (getenv "KONTINUUM_HOT_MOE_SWIZZLE" #f)))
    (if (or (and (string? env-sw) (string=? env-sw "0"))
            (not coal-st) (not res-zm?)
            (not (swizzle-wks-hot-moe-admissible? #t gu-type 8 H ff-e 16384))
            (not (swizzle-wks-hot-moe-admissible? #f dn-type 8 H ff-e 8192))
            (fx<= nl 0) (fx<= E 0) (fx> E 512))
      #f
      (let* ((gu-nt32   (fxquotient (fx* 2 ff-e) 32))
             (gu-nk64   (fxquotient H 64))
             (dn-nt32   (fxquotient H 32))
             (dn-nk64   (fxquotient ff-e 64))
             (gu-tiles  (fx* gu-nt32 gu-nk64))
             (dn-tiles  (fx* dn-nt32 dn-nk64))
             (gu-bytes  (* gu-tiles 1152))
             (dn-bytes  (* dn-tiles 1152))
             (per-exp-b (+ gu-bytes dn-bytes))
             (tel       (host-os-detailed-memory-telemetry))
             (avail-mib (host-memory-telemetry-effective-avail-mib tel))
             (prs       (host-memory-telemetry-kernel-pressure-level tel))
             (swp       (host-memory-telemetry-swapout-pages-per-s tel))
             (k-slots   (adaptive-hot-expert-swizzle-slots-per-layer
                          res-zm? avail-mib 4096 (%resolve-share-pct) per-exp-b nl E prs swp)))
        (if (fx<= k-slots 0)
          #f
          (let* ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_moe_expert_q4gpu" -1 0 0 0 0))
                 (p-g16  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_hot_swiz_wks_w8_v16_f16_q4_0" -1 0 0 0 0))
                 (p-g32  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_hot_swiz_wks_w8_v16_f32_q4_0" -1 0 0 0 0))
                 (p-d16  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_hot_swiz_wks_w4_v16_f16_q4_0" -1 0 0 0 0))
                 (p-d32  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_hot_swiz_wks_w4_v16_f32_q4_0" -1 0 0 0 0)))
            (if (or (fx< p-pack 0) (fx< p-g16 0) (fx< p-g32 0) (fx< p-d16 0) (fx< p-d32 0))
              #f
              (let ((sgv  (make-s32vector nl -1))
                    (sdv  (make-s32vector nl -1))
                    (gav  (make-s32vector nl -1))
                    (dav  (make-s32vector nl -1))
                    (seid (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* (fxmax 16 k-slots) 4)) 0))
                    (z-e2 (make-u32vector (fx* E 2) 0))
                    (hvec (make-vector nl #f))
                    (ok?  #t))
                (when (fx< seid 0) (set! ok? #f))
                (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
                  (let ((b-sg (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                        (b-sd (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                        (b-ga (gpu-prog-alloc-raw-buf! prog (* k-slots gu-bytes) 0))
                        (b-da (gpu-prog-alloc-raw-buf! prog (* k-slots dn-bytes) 0)))
                    (if (or (fx< b-sg 0) (fx< b-sd 0) (fx< b-ga 0) (fx< b-da 0))
                      (begin
                        (when (fx>= b-sg 0) (gpu-prog-free-buf! prog b-sg))
                        (when (fx>= b-sd 0) (gpu-prog-free-buf! prog b-sd))
                        (when (fx>= b-ga 0) (gpu-prog-free-buf! prog b-ga))
                        (when (fx>= b-da 0) (gpu-prog-free-buf! prog b-da))
                        (set! ok? #f))
                      (begin
                        (gpu-prog-write-u32! prog b-sg 0 z-e2 (fx* E 2))
                        (gpu-prog-write-u32! prog b-sd 0 z-e2 (fx* E 2))
                        (s32vector-set! sgv l b-sg)
                        (s32vector-set! sdv l b-sd)
                        (s32vector-set! gav l b-ga)
                        (s32vector-set! dav l b-da)
                        (vector-set! hvec l (make-s32vector E 0))))))
                (if (not ok?)
                  (begin
                    (when (fx>= seid 0) (gpu-prog-free-buf! prog seid))
                    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                      (when (fx>= (s32vector-ref sgv l) 0) (gpu-prog-free-buf! prog (s32vector-ref sgv l)))
                      (when (fx>= (s32vector-ref sdv l) 0) (gpu-prog-free-buf! prog (s32vector-ref sdv l)))
                      (when (fx>= (s32vector-ref gav l) 0) (gpu-prog-free-buf! prog (s32vector-ref gav l)))
                      (when (fx>= (s32vector-ref dav l) 0) (gpu-prog-free-buf! prog (s32vector-ref dav l))))
                    #f)
                  (let ((arena (make-expert-slab-hot-swizzle-arena
                                 prog nl E H ff-e k-slots gu-tiles dn-tiles gu-bytes dn-bytes
                                 sgv sdv gav dav seid p-pack p-g16 p-g32 p-d16 p-d32
                                 hvec 0 #f 0 0.0 (* nl k-slots per-exp-b) #f)))
                    (concurrent-table-set! +coal-swizzle-arenas+ coal-st arena)
                    arena))))))))))

;; Sample recent GPU router `b-top-ids` across all layers into per-layer popularity histograms.
(def (expert-slab-hot-swizzle-arena-observe-top-ids!
       (arena : expert-slab-hot-swizzle-arena) (lays : :vector)
       (lay-b-ids-fn : :procedure) (n-rows : :fixnum) (K : :fixnum)) => :fixnum
  (using (a arena :- expert-slab-hot-swizzle-arena)
    (if (or a.closed? (fx<= n-rows 0) (fx<= K 0))
      0
      (let* ((cnt (fxmin 512 (fx* n-rows K)))
             (tmp (make-u32vector cnt 0))
             (added 0))
        (do ((l 0 (fx+ l 1))) ((fx>= l a.nl))
          (let ((bid (:- (lay-b-ids-fn (vector-ref lays l)) :fixnum))
                (hv  (:- (vector-ref a.hist-vec l) :s32vector)))
            (when (fx>= bid 0)
              (gpu-prog-read-u32! a.prog bid 0 tmp cnt)
              (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                (let ((eid (u32vector-ref tmp i)))
                  (when (and (fx>= eid 0) (fx< eid a.E))
                    (s32vector-set! hv eid (fx+ (s32vector-ref hv eid) 1))
                    (set! added (fx+ added 1))))))))
        (set! a.obs-total (fx+ a.obs-total added))
        added))))

(def (%select-top-k-eids (hv : :s32vector) (E : :fixnum) (k : :fixnum)) => :u32vector
  (let ((used (make-u8vector E 0))
        (out  (make-u32vector k 0)))
    (do ((s 0 (fx+ s 1))) ((fx>= s k))
      (let ((best-e -1) (best-c -1))
        (do ((e 0 (fx+ e 1))) ((fx>= e E))
          (when (fx= (u8vector-ref used e) 0)
            (let ((c (s32vector-ref hv e)))
              (when (fx> c best-c)
                (set! best-c c)
                (set! best-e e)))))
        (let ((pick (if (fx>= best-e 0) best-e s)))
          (u8vector-set! used pick 1)
          (u32vector-set! out s pick))))
    out))

;; Pack Top-`k-slots` hottest experts per layer into `128 B`-aligned `Q4_0_GPU` tiles
;; and strictly enforce `gpu-prog-wait-ticket!` fence BEFORE publishing `swiz_e2addr` pointers!
(def (expert-slab-hot-swizzle-arena-pack-top-k!
       (arena : expert-slab-hot-swizzle-arena)
       (e2addr-gu-bufs : :s32vector)
       (e2addr-dn-bufs : :s32vector)) => :boolean
  (using (a arena :- expert-slab-hot-swizzle-arena)
    (if (or a.closed? (fx<= a.k-slots 0))
      #f
      (let* ((t0       (%now-ms))
             (gu-n     (fx* 2 a.ff-e))
             (gu-nt32  (fxquotient gu-n 32))
             (gu-nk64  (fxquotient a.H 64))
             (dn-nt32  (fxquotient a.H 32))
             (dn-nk64  (fxquotient a.ff-e 64))
             (se-str   (fx* (fxmax 16 a.k-slots) 4))
             (ndisp    (fx+ 1 (fx* 2 a.nl)))
             (tape     (make-u8vector (fx* (fx+ ndisp 2) +dev-disp-bytes+) 0))
             (topvs    (make-vector a.nl #f))
             (e2-out   (make-u32vector (fx* a.E 2) 0))
             (ok?      #t))
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
        (do ((l 0 (fx+ l 1))) ((fx>= l a.nl))
          (let* ((hv   (:- (vector-ref a.hist-vec l) :s32vector))
                 (topv (%select-top-k-eids hv a.E a.k-slots))
                 (soff (fx* l se-str))
                 (e2g  (s32vector-ref e2addr-gu-bufs l))
                 (e2d  (s32vector-ref e2addr-dn-bufs l))
                 (gab  (s32vector-ref a.gu-arena-bufs l))
                 (dab  (s32vector-ref a.dn-arena-bufs l)))
            (vector-set! topvs l topv)
            (gpu-prog-write-u32! a.prog a.slot-eids-buf soff topv a.k-slots)
            (pack-gpu-dispatch-256b! tape (fx+ 1 (fx* 2 l)) +dev-disp-tg+ a.pso-pack
              gu-nt32 (fx* a.k-slots gu-nk64) 1 128 1 1
              (list (list 0 (%h-dev e2g)) (list 1 (%h-dev a.slot-eids-buf) soff) (list 2 (%h-dev gab)))
              (list (list 3 gu-n) (list 4 a.H) (list 5 a.k-slots) (list 6 a.gu-exp-tiles)))
            (pack-gpu-dispatch-256b! tape (fx+ 2 (fx* 2 l)) +dev-disp-tg+ a.pso-pack
              dn-nt32 (fx* a.k-slots dn-nk64) 1 128 1 1
              (list (list 0 (%h-dev e2d)) (list 1 (%h-dev a.slot-eids-buf) soff) (list 2 (%h-dev dab)))
              (list (list 3 a.H) (list 4 a.ff-e) (list 5 a.k-slots) (list 6 a.dn-exp-tiles)))))
        (let ((tk (gpu-prog-submit-tape! a.prog tape ndisp)))
          (if (or (not (fixnum? tk)) (fx< tk 0))
            (set! ok? #f)
            (begin
              ;; STRICT PACK-BEFORE-PUBLISH FENCE (`aswcSwizzlePublishProtocol`)!
              (gpu-prog-wait-ticket! a.prog tk)
              (gpu-prog-release-tickets! a.prog)
              (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l a.nl)))
                (let* ((topv   (:- (vector-ref topvs l) :u32vector))
                       (gab    (s32vector-ref a.gu-arena-bufs l))
                       (dab    (s32vector-ref a.dn-arena-bufs l))
                       (sgb    (s32vector-ref a.swiz-e2addr-gu-v l))
                       (sdb    (s32vector-ref a.swiz-e2addr-dn-v l))
                       (g-base (%read-buf-gpu-addr64 a.prog sgb gab))
                       (d-base (%read-buf-gpu-addr64 a.prog sdb dab)))
                  (if (or (<= g-base 0) (<= d-base 0))
                    (set! ok? #f)
                    (begin
                      ;; Publish GU swizzle addresses
                      (do ((i 0 (fx+ i 1))) ((fx>= i (fx* a.E 2))) (u32vector-set! e2-out i 0))
                      (do ((s 0 (fx+ s 1))) ((fx>= s a.k-slots))
                        (let ((eid (u32vector-ref topv s))
                              (adr (+ g-base (* s a.gu-exp-bytes))))
                          (u32vector-set! e2-out (fx* eid 2) (bitwise-and adr #xFFFFFFFF))
                          (u32vector-set! e2-out (fx+ (fx* eid 2) 1) (bitwise-and (arithmetic-shift adr -32) #xFFFFFFFF))))
                      (gpu-prog-write-u32! a.prog sgb 0 e2-out (fx* a.E 2))
                      ;; Publish Down swizzle addresses
                      (do ((i 0 (fx+ i 1))) ((fx>= i (fx* a.E 2))) (u32vector-set! e2-out i 0))
                      (do ((s 0 (fx+ s 1))) ((fx>= s a.k-slots))
                        (let ((eid (u32vector-ref topv s))
                              (adr (+ d-base (* s a.dn-exp-bytes))))
                          (u32vector-set! e2-out (fx* eid 2) (bitwise-and adr #xFFFFFFFF))
                          (u32vector-set! e2-out (fx+ (fx* eid 2) 1) (bitwise-and (arithmetic-shift adr -32) #xFFFFFFFF))))
                      (gpu-prog-write-u32! a.prog sdb 0 e2-out (fx* a.E 2)))))))))
        (when ok?
          (set! a.populated? #t)
          (set! a.pack-count (fx+ a.pack-count 1))
          (set! a.pack-ms (fl- (%now-ms) t0))
          (concurrent-table-set! +swizzle-last-refresh-obs+ arena a.obs-total))
        ok?))))

;; Pure Lean-bound quiescent steady-state swizzle refresh check:
;; strictly forbids active turns, OS pressure, swapouts, or > 2 repacks.
(def (expert-slab-hot-swizzle-arena-quiescent-refresh-admissible?
       (arena : expert-slab-hot-swizzle-arena) (active-turns : :fixnum := 0)) => :boolean
  (using (a arena :- expert-slab-hot-swizzle-arena)
    (if (or a.closed? (not a.populated?))
      #f
      (let* ((tel   (host-os-detailed-memory-telemetry))
             (lobs  (:- (concurrent-table-ref +swizzle-last-refresh-obs+ arena 0) :fixnum)))
        (quiescent-swizzle-refresh-admissible?
          #t a.populated? active-turns a.obs-total lobs 30720 a.pack-count 2
          (host-memory-telemetry-kernel-pressure-level tel)
          (host-memory-telemetry-swapout-pages-per-s tel))))))

(def (expert-slab-hot-swizzle-arena-close! coal-st prog) => :void
  (let ((a (and coal-st (concurrent-table-ref +coal-swizzle-arenas+ coal-st #f))))
    (when coal-st (concurrent-table-delete! +coal-swizzle-arenas+ coal-st))
    (when a (concurrent-table-delete! +swizzle-last-refresh-obs+ a))
    (when (and (expert-slab-hot-swizzle-arena? a)
               (not (expert-slab-hot-swizzle-arena-closed? (:- a expert-slab-hot-swizzle-arena))))
      (using (ar a :- expert-slab-hot-swizzle-arena)
        (set! ar.closed? #t)
        (when prog
          (when (fx>= ar.slot-eids-buf 0) (gpu-prog-free-buf! prog ar.slot-eids-buf))
          (do ((l 0 (fx+ l 1))) ((fx>= l ar.nl))
            (when (fx>= (s32vector-ref ar.swiz-e2addr-gu-v l) 0) (gpu-prog-free-buf! prog (s32vector-ref ar.swiz-e2addr-gu-v l)))
            (when (fx>= (s32vector-ref ar.swiz-e2addr-dn-v l) 0) (gpu-prog-free-buf! prog (s32vector-ref ar.swiz-e2addr-dn-v l)))
            (when (fx>= (s32vector-ref ar.gu-arena-bufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref ar.gu-arena-bufs l)))
            (when (fx>= (s32vector-ref ar.dn-arena-bufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref ar.dn-arena-bufs l))))))))
  (void))

(def (expert-slab-hot-swizzle-arena-stats arena) => :list
  (if (not (expert-slab-hot-swizzle-arena? arena))
    '()
    (using (a arena :- expert-slab-hot-swizzle-arena)
      `((k-slots    . ,a.k-slots)
        (populated? . ,a.populated?)
        (pack-count . ,a.pack-count)
        (pack-ms    . ,a.pack-ms)
        (pack-mib   . ,(/ (exact->inexact a.pack-bytes) 1048576.0))
        (obs-total  . ,a.obs-total)))))
