;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind
;;;
;;; Single-CB Metal 3 GPU-Resident Indirect Expert-Slab Dispatch Table,
;;; Tier-1 / Surge / Tier-2 Address Sync, and Universal Profitability-Gated
;;; `Concurrent-DAG` Superblock Assembler & Runner (`RUNTIME_IMPORTS_SERVER=0`).

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-tape-concurrent?
                 dag-concurrent-profitable?
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-lookup-slot)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 +single-cb-max-batch+ bounded-kl-b1-effective-floor-q16 single-cb-preseed-slot-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "expert-slab-coalesced-ind.ss")

(export
  current-fused-ind-live-h-mbits
  current-fused-ind-miss-promote-hook
  (struct-out expert-slab-ind-table)
  expert-slab-ind-create!
  expert-slab-ind-preseed-pool!
  expert-slab-ind-sync-unbind!
  expert-slab-ind-sync-bind!
  expert-slab-ind-sync-bind-u64!
  expert-slab-ind-sync-bind-surge-u64!
  expert-slab-ind-sync-unbind-eid!
  expert-slab-ind-attach-t2-ring!
  expert-slab-ind-t2-unbind-slot!
  expert-slab-ind-t2-bind-slot!
  expert-slab-ind-set-surge-cap-extra!
  expert-slab-ind-set-q2-surge-cap-extra!
  expert-slab-ind-set-min-live-per-layer!
  %ind-effective-min-live
  expert-slab-ind-assemble-superblock!
  expert-slab-ind-prewarm-sb-cache!
  expert-slab-ind-run-superblock!
  expert-slab-b1-safe-floor-q16
  expert-slab-ind-close!
  expert-slab-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct expert-slab-ind-table
  ((n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (cap-per-layer : :fixnum)
   (H : :fixnum) (b-x : :fixnum) (save-x-buf : :fixnum) (layer-end-ops : :s32vector)
   (pso-gu-ind-v : :s32vector) (pso-dn-ind-v : :s32vector)
   (e2addr-gu-bufs : :s32vector) (e2addr-dn-bufs : :s32vector) (eff-w-bufs : :s32vector)
   (slot-eids-by-layer : :vector) (miss-flag-buf : :fixnum)
   (miss-u32 : :u32vector) (zero-u32 : :u32vector) (sample-ids-u32 : :u32vector)
   (tape-u8 : :u8vector) (tape-cap : :fixnum)
   (sb-cache : :t) (sb-cache-enc : :t) (sb-cache-rev : :fixnum)
   (fast-1cb-hits : :fixnum) (fast-1cb-fallbacks : :fixnum)
   (superblock-hits : :fixnum) (superblock-misses : :fixnum)
   (consec-clean : :fixnum) (roi-score : :fixnum) (cooldown-left : :fixnum)
   (last-miss-layer : :fixnum) (closed? : :boolean) (coal-st : :t)
   ;; Unified Tier-1 U Elastic Surge U Tier-2 Ring direct GPU addressing
   (t2-ready? : :boolean) (t2-sc : :fixnum)
   (t2-base-gu : :integer) (t2-base-dn : :integer)
   (t2-gs : :integer) (t2-ds : :integer)
   (t2-slot-layer : :s32vector) (t2-slot-eid : :s32vector)
   (t2-binds : :fixnum) (t2-evicts : :fixnum) (t2-tmp2 : :u32vector)
   (surge-cap-extra : :fixnum)
   (q2-surge-cap-extra : :fixnum)
   (min-live-per-layer : :fixnum)
   ;; Profitability-gated Concurrent-DAG compilation telemetry
   (dag-tapes : :fixnum) (dag-bars-emit : :fixnum) (dag-bars-saved : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-ind-table)

(def (%ind-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%ind-h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def current-fused-ind-live-h-mbits (make-parameter -1))
(def current-fused-ind-miss-promote-hook (make-parameter #f))
(def +ind-sb-slot-clones+ (make-concurrent-table 16 eq? eq?-hash))

;; Exact disjoint-region DAG descriptors for Coalesced MoE (`COLD || HOT [|| Q2]` overlap).
(def (%ind-record-coal-dag! (dnodes : :vector) (c0 : :fixnum) (mnd : :fixnum)
                            (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                            (h-ma : :fixnum) (h-ym : :fixnum) (h-wb : :fixnum)
                            (h-mf : :fixnum) (h-cm : :fixnum) (h-bv : :fixnum) (h-yp : :fixnum)) => :void
  (vector-set! dnodes c0
    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all)]
                   [(make-dag-access h-wb 'all) (make-dag-access h-bv 'all)
                    (make-dag-access h-cm 'all) (make-dag-access h-mf 'all)] #f))
  (vector-set! dnodes (fx+ c0 1)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'cold)] #f))
  (vector-set! dnodes (fx+ c0 2)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'hot)] #f))
  (if (fx= mnd 8)
    (begin
      (vector-set! dnodes (fx+ c0 3)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                       [(make-dag-access h-ma 'q2)] #f))
      (vector-set! dnodes (fx+ c0 4)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                       [(make-dag-access h-yp 'cold)] #f))
      (vector-set! dnodes (fx+ c0 5)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                       [(make-dag-access h-yp 'hot)] #f))
      (vector-set! dnodes (fx+ c0 6)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'q2)]
                       [(make-dag-access h-yp 'q2)] #f))
      (vector-set! dnodes (fx+ c0 7)
        (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                       [(make-dag-access h-ym 'all)] #f)))
    (begin
      (vector-set! dnodes (fx+ c0 3)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                       [(make-dag-access h-yp 'cold)] #f))
      (vector-set! dnodes (fx+ c0 4)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                       [(make-dag-access h-yp 'hot)] #f))
      (vector-set! dnodes (fx+ c0 5)
        (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                       [(make-dag-access h-ym 'all)] #f))))
  (void))

(def (%ind-ensure-tape! (tbl : expert-slab-ind-table) (need : :fixnum)) => :u8vector
  (if (fx<= need (expert-slab-ind-table-tape-cap tbl))
    (expert-slab-ind-table-tape-u8 tbl)
    (let ()
      (def nc (let lp ((c (fxmax 512 (expert-slab-ind-table-tape-cap tbl))))
                (if (fx>= c need) c (lp (fx* c 2)))))
      (def nt (make-u8vector (fx* nc +dev-disp-bytes+) 0))
      (set! (expert-slab-ind-table-tape-u8 tbl) nt)
      (set! (expert-slab-ind-table-tape-cap tbl) nc)
      nt)))

;; Model-blind discovery of the residual stream buffer `b-x` and each layer's post-merge end-op.
(def (%ind-discover-layer-ends prog (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure))
  (let* ((nl   (vector-length lays))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (r0   (:- (lay-router-fn (vector-ref lays 0)) :fixnum))
         (_    (gpu-prog-read-op prog r0 meta))
         (bx   (:- (u32vector-ref meta 1) :fixnum))
         (ends (make-s32vector nl -1)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) (values bx ends))
      (let ((mlo (:- (lay-merge-fn (vector-ref lays l)) :fixnum))
            (lim (if (fx< (fx+ l 1) nl) (:- (lay-router-fn (vector-ref lays (fx+ l 1))) :fixnum) nops)))
        (let scan ((op mlo))
          (if (fx>= op lim)
            (s32vector-set! ends l -1)
            (begin
              (gpu-prog-read-op prog op meta)
              (let* ((k (u32vector-ref meta 0))
                     (w (cond ((or (fx= k +mg-op-merge-norm-scale+) (fx= k +mg-op-residual-add+)) (u32vector-ref meta 3))
                              ((fx= k +mg-op-rmsnorm-add+) (u32vector-ref meta 2))
                              (else -1))))
                (if (fx= w bx)
                  (s32vector-set! ends l (fx+ op 1))
                  (scan (fx+ op 1)))))))))))

(def (%ind-resolve-layer-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (def gv (make-s32vector nl -1))
  (def dv (make-s32vector nl -1))
  (def ok? #t)
  (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
    (let* ((ly (vector-ref lays l))
           (gt (if (procedure? gu-type-fn) (:- (gu-type-fn ly) :fixnum) 2))
           (dt (if (procedure? dn-type-fn) (:- (dn-type-fn ly) :fixnum) 2))
           (gn (case gt ((2) "mg_moe_gu_ind_q4_0") ((12) "mg_moe_gu_ind_q4_k") (else #f)))
           (dn (case dt
                 ((2) "mg_moe_down_ind_q4_0") ((6) "mg_moe_down_ind_q5_0") ((8) "mg_moe_down_ind_q8_0")
                 ((12) "mg_moe_down_ind_q4_k") ((13) "mg_moe_down_ind_q5_k") ((14) "mg_moe_down_ind_q6_k")
                 ((23) "mg_moe_down_ind_iq4xs") (else #f)))
           (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
           (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
      (if (and (fx>= pg 0) (fx>= pd 0))
        (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd))
        (set! ok? #f))))
  (values ok? gv dv))

(def (expert-slab-ind-create! prog (nl : :fixnum) (E : :fixnum) (K : :fixnum) (H : :fixnum) (cap : :fixnum)
                              (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure)
                              (lay-gu-type-fn #f) (lay-dn-type-fn #f))
  (let-values (((pso-ok? p-gu-v p-dn-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0) (fx> H 0))
                  (%ind-resolve-layer-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f (make-s32vector 0) (make-s32vector 0)))))
    (if (not pso-ok?)
      #f
      (let-values (((bx ends) (%ind-discover-layer-ends prog lays lay-router-fn lay-merge-fn)))
        (def gbufs (make-s32vector nl -1))
        (def dbufs (make-s32vector nl -1))
        (def wbufs (make-s32vector nl -1))
        (def seids (make-vector nl #f))
        (def mflag (gpu-prog-alloc-raw-buf! prog 4 0))
        (def savex (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* +single-cb-max-batch+ (fx* H 4))) 0))
        (def z64   (make-u8vector (fx* E 8) 0))
        (def ok?   (and (fx>= mflag 0) (fx>= savex 0)))
        (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
          (let ((gb (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                (db (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                (wb (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 2048 +single-cb-max-batch+) (fx* (fxmax 8 K) 4)) 0)))
            (if (and (fx>= gb 0) (fx>= db 0) (fx>= wb 0))
              (begin (gpu-prog-write-u8! prog gb 0 z64 (fx* E 8))
                     (gpu-prog-write-u8! prog db 0 z64 (fx* E 8))
                     (s32vector-set! gbufs l gb) (s32vector-set! dbufs l db) (s32vector-set! wbufs l wb)
                     (vector-set! seids l (make-s32vector (fxmax cap E) -1)))
              (begin (when (fx>= gb 0) (gpu-prog-free-buf! prog gb))
                     (when (fx>= db 0) (gpu-prog-free-buf! prog db))
                     (when (fx>= wb 0) (gpu-prog-free-buf! prog wb))
                     (set! ok? #f)))))
        (if (not ok?)
          (begin
            (when (fx>= mflag 0) (gpu-prog-free-buf! prog mflag))
            (when (fx>= savex 0) (gpu-prog-free-buf! prog savex))
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)))
              (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)))
              (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l))))
            #f)
          (make-expert-slab-ind-table
            nl E K cap H bx savex ends p-gu-v p-dn-v gbufs dbufs wbufs seids mflag
            (make-u32vector 1 0) (make-u32vector 1 0) (make-u32vector (fxmax 8 K) 0)
            (make-u8vector (fx* 768 +dev-disp-bytes+) 0) 768 (make-hash-table) #f -1
            0 0 0 0 (if (fx>= cap E) 2 0) 8 0 -1 #f
            (expert-slab-coal-ind-create! prog nl H lays lay-gu-type-fn lay-dn-type-fn)
            #f 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0) 0 0 0
            0 0 0))))))

(def (expert-slab-ind-preseed-pool! tbl (lays : :vector) (materialize-fn : :procedure)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (def nl   (fxmin t.n-layers (vector-length lays)))
      (def K    (fxmax 1 t.top-k))
      (def npre (single-cb-preseed-slot-count t.cap-per-layer K t.n-experts))
      (when (fx> npre 0)
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((lay (vector-ref lays l)))
            (let lp ((e0 0))
              (when (fx< e0 npre)
                (let* ((e1 (fxmin npre (fx+ e0 K)))
                       (chunk (let clp ((j e0) (acc '()))
                                (if (fx>= j e1) (reverse acc) (clp (fx+ j 1) (cons j acc))))))
                  (materialize-fn lay chunk)
                  (lp e1))))))
        (when (fx>= (fx* t.cap-per-layer 100) (fx* t.n-experts 70))
          (set! t.consec-clean 2)))))
  (void))

(def (expert-slab-ind-sync-unbind! tbl prog (li : :fixnum) (slot : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (def sev (:- (vector-ref t.slot-eids-by-layer li) :s32vector))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (let ((old (s32vector-ref sev slot)))
          (when (fx>= old 0)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-gu-bufs li) old +dev-buf-dummy+)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-dn-bufs li) old +dev-buf-dummy+)
            (s32vector-set! sev slot -1))))))
  (void))

(def (expert-slab-ind-sync-bind! tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum)
                                 (gwid : :fixnum) (dwid : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (def sev (:- (vector-ref t.slot-eids-by-layer li) :s32vector))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-gu-bufs li) eid (bitwise-ior +dev-buf-weight+ gwid))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-dn-bufs li) eid (bitwise-ior +dev-buf-weight+ dwid))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))))
  (void))

(def (%ind-write-u64-addr! prog (bid : :fixnum) (eid : :fixnum) (addr : :integer) (tmp2 : :u32vector)) => :void
  (u32vector-set! tmp2 0 (bitwise-and addr #xFFFFFFFF))
  (u32vector-set! tmp2 1 (bitwise-and (arithmetic-shift addr -32) #xFFFFFFFF))
  (gpu-prog-write-u32! prog bid (fx* eid 8) tmp2 2)
  (void))

(def (%ind-clear-t2-match! (t : expert-slab-ind-table) (li : :fixnum) (eid : :fixnum)) => :void
  (when (expert-slab-ind-table-t2-ready? t)
    (let ((slv  (expert-slab-ind-table-t2-slot-layer t))
          (sev2 (expert-slab-ind-table-t2-slot-eid t))
          (sc   (expert-slab-ind-table-t2-sc t)))
      (do ((s 0 (fx+ s 1))) ((fx>= s sc))
        (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
          (s32vector-set! slv s -1)
          (s32vector-set! sev2 s -1)))))
  (void))

(def (expert-slab-ind-sync-bind-u64! tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum)
                                     (ga : :integer) (da : :integer)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (def sev (:- (vector-ref t.slot-eids-by-layer li) :s32vector))
      (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-gu-bufs li) eid ga t.t2-tmp2)
      (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-dn-bufs li) eid da t.t2-tmp2)
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))
      (%ind-clear-t2-match! t li eid)))
  (void))

(def (expert-slab-ind-sync-bind-surge-u64! tbl prog (li : :fixnum) (eid : :fixnum)
                                           (ga : :integer) (da : :integer)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (when (and (fx>= li 0) (fx< li t.n-layers) (fx>= eid 0) (fx< eid t.n-experts))
        (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-gu-bufs li) eid ga t.t2-tmp2)
        (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-dn-bufs li) eid da t.t2-tmp2)
        (%ind-clear-t2-match! t li eid))))
  (void))

(def (expert-slab-ind-sync-unbind-eid! tbl prog (li : :fixnum) (eid : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (when (and (fx>= li 0) (fx< li t.n-layers) (fx>= eid 0) (fx< eid t.n-experts))
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-gu-bufs li) eid +dev-buf-dummy+)
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-dn-bufs li) eid +dev-buf-dummy+))))
  (void))

(def (expert-slab-ind-set-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (expert-slab-ind-table? tbl)
    (set! (expert-slab-ind-table-surge-cap-extra (:- tbl expert-slab-ind-table)) (fxmax 0 extra)))
  (void))

(def (expert-slab-ind-set-q2-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (expert-slab-ind-table? tbl)
    (set! (expert-slab-ind-table-q2-surge-cap-extra (:- tbl expert-slab-ind-table)) (fxmax 0 extra)))
  (void))

(def (expert-slab-ind-set-min-live-per-layer! tbl (min-live : :fixnum)) => :void
  (when (expert-slab-ind-table? tbl)
    (set! (expert-slab-ind-table-min-live-per-layer (:- tbl expert-slab-ind-table)) (fxmax 0 min-live)))
  (void))

(def (%ind-effective-min-live (tbl : expert-slab-ind-table) (fl-spec-q16 : :fixnum)) => :fixnum
  (let ((q4-cap (fxmin (expert-slab-ind-table-n-experts tbl)
                       (fx+ (expert-slab-ind-table-cap-per-layer tbl)
                            (expert-slab-ind-table-surge-cap-extra tbl)))))
    (if (fx>= fl-spec-q16 65536)
      q4-cap
      (let* ((q2-ext (expert-slab-ind-table-q2-surge-cap-extra tbl))
             (cap    (fxmin (expert-slab-ind-table-n-experts tbl) (fx+ q4-cap q2-ext)))
             (ml     (expert-slab-ind-table-min-live-per-layer tbl)))
        (if (fx> ml 0) (fxmin cap ml) q4-cap)))))

(def (expert-slab-ind-attach-t2-ring!
       tbl prog (sc : :fixnum) (sgu-buf : :fixnum) (sdn-buf : :fixnum)
       (gs : :integer) (ds : :integer)) => :boolean
  (if (or (not (expert-slab-ind-table? tbl))
          (expert-slab-ind-table-closed? (:- tbl expert-slab-ind-table))
          (fx<= sc 0) (fx< sgu-buf 0) (fx< sdn-buf 0) (<= gs 0) (<= ds 0))
    #f
    (using (t tbl :- expert-slab-ind-table)
      (def gb0 (s32vector-ref t.e2addr-gu-bufs 0))
      (def db0 (s32vector-ref t.e2addr-dn-bufs 0))
      (def rcg (gpu-prog-write-handle-gpu-addr! prog gb0 0 (%ind-h-dev sgu-buf)))
      (def rcd (gpu-prog-write-handle-gpu-addr! prog db0 0 (%ind-h-dev sdn-buf)))
      (if (and (fixnum? rcg) (fx= rcg 0) (fixnum? rcd) (fx= rcd 0))
        (let* ((bg (begin (gpu-prog-read-u32! prog gb0 0 t.t2-tmp2 2)
                          (+ (u32vector-ref t.t2-tmp2 0) (* (u32vector-ref t.t2-tmp2 1) 4294967296))))
               (bd (begin (gpu-prog-read-u32! prog db0 0 t.t2-tmp2 2)
                          (+ (u32vector-ref t.t2-tmp2 0) (* (u32vector-ref t.t2-tmp2 1) 4294967296)))))
          (gpu-prog-write-handle-gpu-addr! prog gb0 0 +dev-buf-dummy+)
          (gpu-prog-write-handle-gpu-addr! prog db0 0 +dev-buf-dummy+)
          (if (and (> bg 0) (> bd 0))
            (begin
              (set! t.t2-ready? #t) (set! t.t2-sc sc)
              (set! t.t2-base-gu bg) (set! t.t2-base-dn bd)
              (set! t.t2-gs gs) (set! t.t2-ds ds)
              (set! t.t2-slot-layer (make-s32vector sc -1))
              (set! t.t2-slot-eid (make-s32vector sc -1))
              #t)
            #f))
        #f))))

(def (expert-slab-ind-t2-unbind-slot!
       tbl prog pool (s : :fixnum) (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-ind-table? tbl) (pre-wired-pool-state? pool))
    (using (t tbl :- expert-slab-ind-table)
      (when (and (not t.closed?) t.t2-ready? (fx>= s 0) (fx< s t.t2-sc))
        (let ((oli (s32vector-ref t.t2-slot-layer s))
              (oe  (s32vector-ref t.t2-slot-eid s)))
          (when (and (fx>= oli 0) (fx>= oe 0))
            (s32vector-set! t.t2-slot-layer s -1)
            (s32vector-set! t.t2-slot-eid s -1)
            (when (and (fx< (pre-wired-pool-lookup-slot pool oli oe) 0)
                       (or (not (procedure? surge-lookup-fn))
                           (fx< (:- (surge-lookup-fn oli oe) :fixnum) 0)))
              (unless (and (procedure? q2-restore-fn) (q2-restore-fn oli oe))
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-gu-bufs oli) oe +dev-buf-dummy+)
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref t.e2addr-dn-bufs oli) oe +dev-buf-dummy+))
              (set! t.t2-evicts (fx+ t.t2-evicts 1))))))))
  (void))

(def (expert-slab-ind-t2-bind-slot!
       tbl prog pool (s : :fixnum) (li : :fixnum) (eid : :fixnum)
       (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-ind-table? tbl) (pre-wired-pool-state? pool))
    (using (t tbl :- expert-slab-ind-table)
      (when (and (not t.closed?) t.t2-ready?
                 (fx>= s 0) (fx< s t.t2-sc)
                 (fx>= li 0) (fx< li t.n-layers)
                 (fx>= eid 0) (fx< eid t.n-experts)
                 (fx< (pre-wired-pool-lookup-slot pool li eid) 0)
                 (or (not (procedure? surge-lookup-fn))
                     (fx< (:- (surge-lookup-fn li eid) :fixnum) 0)))
        (let ((oli (s32vector-ref t.t2-slot-layer s))
              (oe  (s32vector-ref t.t2-slot-eid s)))
          (when (and (fx>= oli 0) (fx>= oe 0) (not (and (fx= oli li) (fx= oe eid))))
            (expert-slab-ind-t2-unbind-slot! tbl prog pool s surge-lookup-fn q2-restore-fn)))
        (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-gu-bufs li) eid
          (+ t.t2-base-gu (* s t.t2-gs)) t.t2-tmp2)
        (%ind-write-u64-addr! prog (s32vector-ref t.e2addr-dn-bufs li) eid
          (+ t.t2-base-dn (* s t.t2-ds)) t.t2-tmp2)
        (s32vector-set! t.t2-slot-layer s li)
        (s32vector-set! t.t2-slot-eid s eid)
        (set! t.t2-binds (fx+ t.t2-binds 1)))))
  (void))

(def (%ind-find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

(def (%ind-count-compute-records (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd)
      c
      (let ((k0 (##u8vector-ref tape (fxarithmetic-shift-left i 8))))
        (lp (fx+ i 1) (if (or (fx= k0 0) (fx= k0 1) (fx= k0 2)) (fx+ c 1) c))))))

;; Assemble contiguous fused-GU super-block `[s .. e]` with per-layer `save-x[li]`
;; checkpoints, Shannon Wave-Union `u-cap`, and UNIVERSAL profitability-gated
;; `MTLDispatchTypeConcurrent` DAG compilation across ALL Over-RAM Mode-A, Mode-B,
;; and Surge-1CB regimes (`dag-concurrent-profitable? n-cmp nbars 10`).
;; Returns `(values tape cur p0-offs p1-offs all-tpl-found? conc?)`.
(def (expert-slab-ind-assemble-superblock!
       (tbl : expert-slab-ind-table) (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (u-cap : :fixnum := 0) (surge-1cb? : :boolean := #f))
  (using (t tbl :- expert-slab-ind-table)
    (def cnt      (fx+ (fx- e s) 1))
    (def h-mf     (%ind-h-dev t.miss-flag-buf))
    (def h-bx     (%ind-h-dev t.b-x))
    (def h-sx     (%ind-h-dev t.save-x-buf))
    (def xb       (fx* B (fx* t.H 4)))
    (def coal     t.coal-st)
    (def coal?    (expert-slab-coal-ind-admissible? coal B t.H t.top-k))
    (def q2-ext   (if (fx>= fl-spec-q16 65536) 0 t.q2-surge-cap-extra))
    (def emit-q2? (fx> q2-ext 0))
    (def mnd      (if coal? (expert-slab-coal-ind-layer-dispatch-count (:- coal expert-slab-coal-ind-state) emit-q2?) 2))
    (def eff-lv   (%ind-effective-min-live tbl fl-spec-q16))
    ;; Skip per-layer `save-x` blits under 100% Tri-Tier Full Pyramid (`eff-lv >= E`, 0 misses possible).
    (def psx?     (and (fx<= B +single-cb-max-batch+) (fx< eff-lv t.n-experts)))
    (def segs     '())
    (def tot-nd   (if save-x? 2 1))
    (let lp ((k 0) (cur-op blk-lo))
      (if (fx>= k cnt)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op blk-hi B pos0 blk-lm? akb)))
          (set! segs (cons (vector 'seg tu8 nd) segs))
          (set! tot-nd (fx+ tot-nd nd)))
        (let* ((lay   (vector-ref lvec (fx+ s k)))
               (li    (:- (lay-idx-fn lay) :fixnum))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
               (mlo   (:- (lay-merge-lo-fn lay) :fixnum))
               (eop   (if (and psx? (fx> k 0))
                        (s32vector-ref t.layer-end-ops (:- (lay-idx-fn (vector-ref lvec (fx+ s (fx- k 1)))) :fixnum))
                        -1)))
          (if (and (fx> eop cur-op) (fx< eop gu-op))
            (let-values (((u1 n1 _s1) (graph-tape-compile-or-patch-range! enc cur-op eop B pos0 #f akb)))
              (let-values (((u2 n2 _s2) (graph-tape-compile-or-patch-range! enc eop gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg u2 n2) (cons (vector 'svx li) (cons (vector 'seg u1 n1) segs)))))
                (set! tot-nd (fx+ tot-nd (fx+ n1 (fx+ n2 (fx+ mnd 1)))))))
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
              (set! segs (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs)))
              (set! tot-nd (fx+ tot-nd (fx+ nd mnd)))))
          (lp (fx+ k 1) mlo))))
    (let* ((tape    (%ind-ensure-tape! tbl (fx+ tot-nd 34)))
           (dnodes  (make-vector (fx+ tot-nd 34) #f))
           (cur     0)
           (p0-acc  '())
           (p1-acc  '())
           (ok-tpl? (fx<= B 16)))
      (when save-x?
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-blit-copy+ 0 xb 0 0 0 0 0
          [[0 h-bx 0] [1 h-sx (if psx? (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xb) 0)]] '())
        (vector-set! dnodes 0 (make-dag-node '() '() #t))
        (set! cur 1))
      (pack-gpu-dispatch-256b! tape cur +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (vector-set! dnodes cur (make-dag-node '() '() #t))
      (set! cur (fx+ cur 1))
      (for-each
        (lambda (it)
          (case (vector-ref it 0)
            ((seg)
             (let ((su (vector-ref it 1)) (nd (vector-ref it 2)))
               (when (fx> nd 0)
                 (let ((boff (fx* cur +dev-disp-bytes+))
                       (snv  (graph-tape-dag-lookup su)))
                   (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape boff)
                   (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                     (vector-set! dnodes (fx+ cur j)
                       (if (and (vector? snv) (fx< j (vector-length snv)))
                         (vector-ref snv j)
                         (dag-extract-conservative-node su j))))
                   (when ok-tpl?
                     (let ((tpl (%ind-find-seg-tpl enc su)))
                       (if tpl
                         (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                               (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                           (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                             (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                           (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                             (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                         (set! ok-tpl? #f))))
                   (set! cur (fx+ cur nd))))))
            ((svx)
             (pack-gpu-dispatch-256b! tape cur +dev-disp-blit-copy+ 0 xb 0 0 0 0 0
               [[0 h-bx 0] [1 h-sx (fx* (vector-ref it 1) xb)]] '())
             (vector-set! dnodes cur (make-dag-node '() '() #t))
             (set! cur (fx+ cur 1)))
            ((moe)
             (let* ((lay  (vector-ref it 1))
                    (li   (:- (lay-idx-fn lay) :fixnum))
                    (H    (:- (lay-H-fn lay) :fixnum))
                    (ff-e (:- (lay-ffe-fn lay) :fixnum))
                    (E    (:- (lay-E-fn lay) :fixnum))
                    (K    (:- (lay-K-fn lay) :fixnum))
                    (act  (:- (lay-act-fn lay) :fixnum))
                    (kmin (if (fx>= fl-spec-q16 65536) K (ect-moe-shannon-k-min K fl-spec-q16)))
                    (h-hm  (%ind-h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                    (h-ids (%ind-h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                    (h-tw  (%ind-h-dev (:- (lay-b-w-fn lay) :fixnum)))
                    (h-ma  (%ind-h-dev (:- (lay-b-act-fn lay) :fixnum)))
                    (h-ym  (%ind-h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                    (h-wb  (%ind-h-dev (s32vector-ref t.eff-w-bufs li)))
                    (c0    cur))
               (if coal?
                 (let ((cs (:- coal expert-slab-coal-ind-state)))
                   (set! cur (expert-slab-coal-ind-pack-layer!
                               cs tape cur li B H ff-e E K act kmin fl-root-q16 fl-spec-q16
                               (s32vector-ref t.e2addr-gu-bufs li) (s32vector-ref t.e2addr-dn-bufs li)
                               (s32vector-ref t.eff-w-bufs li) h-mf
                               (:- (lay-b-hm-fn lay) :fixnum) (:- (lay-b-ids-fn lay) :fixnum)
                               (:- (lay-b-w-fn lay) :fixnum) (:- (lay-b-act-fn lay) :fixnum)
                               (:- (lay-b-ym-fn lay) :fixnum) u-cap emit-q2?))
                   (%ind-record-coal-dag! dnodes c0 mnd h-ids h-tw h-hm h-ma h-ym h-wb h-mf
                     (%ind-h-dev (expert-slab-coal-ind-state-coal-meta-buf cs))
                     (%ind-h-dev (expert-slab-coal-ind-state-bk-valid-buf cs))
                     (%ind-h-dev (expert-slab-coal-ind-state-ym-tmp-buf cs))))
                 (begin
                   (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref t.pso-gu-ind-v li)
                     (%ind-ceil-div ff-e 4) (fx* B K) 1 64 1 1
                     [[0 (%ind-h-dev (s32vector-ref t.e2addr-gu-bufs li))] [1 h-ids] [2 h-tw] [3 h-hm] [4 h-ma] [5 h-wb] [6 h-mf]]
                     [[7 H] [8 ff-e] [9 E] [10 K] [11 fl-root-q16] [12 fl-spec-q16]
                      [13 (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) (fxand act 255)))]])
                   (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref t.pso-dn-ind-v li)
                     (%ind-ceil-div H 4) B 1 256 1 1
                     [[0 (%ind-h-dev (s32vector-ref t.e2addr-dn-bufs li))] [1 h-ids] [2 h-ma] [3 h-wb] [4 h-ym] [5 h-mf]]
                     [[6 H] [7 ff-e] [8 E] [9 K]])
                   (vector-set! dnodes c0
                     (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all)]
                                    [(make-dag-access h-ma 'all) (make-dag-access h-wb 'all) (make-dag-access h-mf 'all)] #f))
                   (vector-set! dnodes (fx+ c0 1)
                     (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-ma 'all) (make-dag-access h-wb 'all)]
                                    [(make-dag-access h-ym 'all) (make-dag-access h-mf 'all)] #f))
                   (set! cur (fx+ cur 2))))))))
        (reverse segs))
      (let ((p0v (list->u32vector (reverse p0-acc)))
            (p1v (list->u32vector (reverse p1-acc))))
        ;; Universal Profitability-Gated Concurrent-DAG across ALL fused-GU Over-RAM regimes
        ;; (`Mode-A`, `Mode-B`, `Surge-1CB`, `coal? = #t/#f`, `B = 1..16`): removes the legacy
        ;; `surge-1cb?` serialization ceiling while enforcing the canonical `10%` barrier-savings gate.
        (if (and (wavefront-inram-concurrent-dag-enabled?) (fx> cur 2))
          (let* ((nv    (make-vector cur #f))
                 (n-cmp (%ind-count-compute-records tape cur))
                 (par   (and (fx>= cur 48)
                             (lambda (fn items)
                               (let* ((v   (list->vector items))
                                      (ln  (vector-length v))
                                      (out (make-vector ln #f)))
                                 (default-ws-pool-for-each-range! 4 ln
                                   (lambda (_wid _scratch lo hi)
                                     (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                       (vector-set! out i (fn (vector-ref v i))))))
                                 (vector->list out))))))
            (do ((k 0 (fx+ k 1))) ((fx>= k cur))
              (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
            (let-values (((du8 dnd dp0 dp1 nbars nsav)
                          (dag-compile-segmented-concurrent-tape! tape nv p0v p1v par)))
              ;; Use exact intra-block `nsav` (never counting `svx` blit encoder switches as saved barriers!).
              (if (dag-concurrent-profitable? n-cmp (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nsav)) 10)
                (begin
                  (set! t.dag-tapes (fx+ t.dag-tapes 1))
                  (set! t.dag-bars-emit (fx+ t.dag-bars-emit nbars))
                  (set! t.dag-bars-saved (fx+ t.dag-bars-saved nsav))
                  (values du8 dnd dp0 dp1 ok-tpl? #t))
                (values tape cur p0v p1v ok-tpl? #f))))
          (values tape cur p0v p1v ok-tpl? #f))))))

(def (%ind-resolve-cached-sb!
       (tbl : expert-slab-ind-table) (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (u-cap : :fixnum) (surge-1cb? : :boolean))
  (using (t tbl :- expert-slab-ind-table)
    (def rev (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                  (object-state-revision (graph-tape-encoder-tape-state enc))))
    (def full-lv? (fx>= (%ind-effective-min-live tbl fl-spec-q16) t.n-experts))
    (when (or (not (eq? enc t.sb-cache-enc)) (not (fx= rev t.sb-cache-rev)))
      (hash-clear! t.sb-cache) (set! t.sb-cache-enc enc) (set! t.sb-cache-rev rev))
    (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
           (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
           (rb-at (lambda (i) (if (and (vector? rb) (fx> (vector-length rb) i)) (vector-ref rb i) -1)))
           (slot-rbs (list (rb-at 0) (rb-at 1) (rb-at 3) (rb-at 8)))
           (skey (list B s e blk-lo blk-hi blk-lm? akb fl-root-q16 fl-spec-q16 save-x? u-cap surge-1cb?
                       (fx> t.q2-surge-cap-extra 0) full-lv?
                       (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                       (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                       (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)))
           (key (cons slot-rbs skey)) (bkey (cons 'slot-base skey)) (ent (hash-get t.sb-cache key)))
      (cond
        (ent
         (let ((u (vector-ref ent 0)))
           (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
           (values u (vector-ref ent 1) (vector-ref ent 4))))
        ((let* ((base (hash-get t.sb-cache bkey))
                (swaps (and (vector? base) (build-slot-rebind-pairs (vector-ref base 0) slot-rbs %ind-h-dev))))
           (and swaps (cons base swaps)))
         => (lambda (hit)
              (let* ((be (vector-ref (car hit) 1)) (nC (vector-ref be 1))
                     (uC (clone-raw-tape-u8-rebind-handles (vector-ref be 0) nC (cdr hit)))
                     (p0C (vector-ref be 2)) (p1C (vector-ref be 3)) (cC (vector-ref be 4)))
                (hash-put! t.sb-cache key (vector uC nC p0C p1C cC))
                (concurrent-table-set! +ind-sb-slot-clones+ tbl
                  (fx+ (:- (concurrent-table-ref +ind-sb-slot-clones+ tbl 0) :fixnum) 1))
                (apply-tape-pos-patches! uC p0C p1C pos0) (values uC nC cC))))
        (else
         (let-values (((tA nA p0v p1v ok-tpl? c?)
                       (expert-slab-ind-assemble-superblock!
                         tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 save-x?
                         lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                         lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn u-cap surge-1cb?)))
           (if ok-tpl?
             (let* ((uA (make-u8vector (fx* (fx+ nA 34) +dev-disp-bytes+) 0)) (ent (vector uA nA p0v p1v c?)))
               (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
               (hash-put! t.sb-cache key ent)
               (unless (hash-get t.sb-cache bkey) (hash-put! t.sb-cache bkey (vector slot-rbs ent)))
               (values uA nA c?))
             (values tA nA c?))))))))

;; Compile-only Over-RAM Fused-GU `sb-cache` prewarm (`stage-slot 0` compile + O(nd) `0 -> 1` clone, 0 GPU submits).
(def (expert-slab-ind-prewarm-sb-cache!
       (tbl : expert-slab-ind-table) prog (enc : graph-tape-encoder) (lvec : :vector)
       (widths : :list) (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean)
       (akb : :fixnum) (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (u-cap : :fixnum := 0) (surge-1cb? : :boolean := #f)) => :fixnum
  (let ((nl (vector-length lvec)) (old-s (:- (gpu-program-stage-slot prog) :fixnum)) (warmed 0))
    (if (or (expert-slab-ind-table-closed? tbl) (fx<= nl 0)) 0
      (dynamic-wind void
        (lambda ()
          (for-each
            (lambda (bw)
              (when (and (fixnum? bw) (fx>= bw 1) (fx<= bw 16))
                (for-each (lambda (sl)
                            (gpu-prog-set-stage-slot! prog sl)
                            (%ind-resolve-cached-sb! tbl enc lvec 0 (fx- nl 1) bw blk-lo blk-hi pos0 blk-lm? akb
                              fl-root-q16 fl-spec-q16 save-x? lay-idx-fn lay-gu-op-fn lay-merge-lo-fn
                              lay-b-hm-fn lay-b-ids-fn lay-b-w-fn lay-b-act-fn lay-b-ym-fn
                              lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn u-cap surge-1cb?)
                            (set! warmed (fx+ warmed 1)))
                          '(0 1))))
            widths)
          warmed)
        (lambda () (gpu-prog-set-stage-slot! prog old-s))))))

;; Execute contiguous super-block `[s .. e]` using zero-allocation cached templates + O(1) `pos0` patch.
(def (expert-slab-ind-run-superblock!
       (tbl : expert-slab-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (tail-tape-pair #f) (u-cap : :fixnum := 0) (surge-1cb? : :boolean := #f)) => :fixnum
  (using (t tbl :- expert-slab-ind-table)
    (def ext-nd (if (pair? tail-tape-pair) (:- (cdr tail-tape-pair) :fixnum) 0))
    (def comp?  (let ((cf (graph-tape-encoder-oopp-compacted-fn enc))) (and cf (cf))))
    (def use-c? (and (fx<= B 16) (not comp?) (fx<= ext-nd 32)))
    (let-values (((tape base-nd conc?)
                  (if use-c?
                    (%ind-resolve-cached-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 save-x?
                      lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                      lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn u-cap surge-1cb?)
                    (let-values (((u n _p0 _p1 _ok c?)
                                  (expert-slab-ind-assemble-superblock!
                                    tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 save-x?
                                    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn u-cap surge-1cb?)))
                      (values u n c?)))))
      (def tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0))
      (def sub-nd (fx+ base-nd (fx+ tb-bar ext-nd)))
      (when (fx> ext-nd 0)
        (when (fx> (fx* sub-nd +dev-disp-bytes+) (u8vector-length tape))
          (let ((nb (%ind-ensure-tape! tbl (fx+ sub-nd 4))))
            (subu8vector-move! tape 0 (fx* base-nd +dev-disp-bytes+) nb 0)
            (set! tape nb)))
        (when (fx> tb-bar 0) (pack-gpu-barrier-256b! tape base-nd))
        (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+)
                           tape (fx* (fx+ base-nd tb-bar) +dev-disp-bytes+)))
      (gpu-prog-write-u32! prog t.miss-flag-buf 0 t.zero-u32 1)
      (let ((tk (gpu-prog-submit-tape! prog tape sub-nd 0)))
        (if (fx< tk 0) -1
          (let ((wrc (gpu-prog-wait-ticket! prog tk)))
            (if (not (fx= wrc 0)) -1
              (begin
                (gpu-prog-read-u32! prog t.miss-flag-buf 0 t.miss-u32 1)
                (u32vector-ref t.miss-u32 0)))))))))

(def (expert-slab-b1-safe-floor-q16 cert-kind (floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum)
                                    (sg-ext : :fixnum := 0) (K : :fixnum := 0)) => :fixnum
  (def fl (bounded-kl-b1-effective-floor-q16 cert-kind floor-q16))
  (def mp (fxmin (:- (.@ (current-epistemic-collapse-think-oopp-spec) think-bkl-min-cap-pct) :fixnum)
                 (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct)))))
  (def sg-ok? (and (fx> sg-ext 0) (fx> K 0) (fx>= sg-ext K) (fx>= cap (fx* K 2))))
  (if (and (not sg-ok?) (fx> E 0) (fx< fl 52429) (fx< (fx* (fxmax 0 cap) 100) (fx* E mp))) 52429 fl))

(def (expert-slab-ind-close! tbl prog) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (using (t tbl :- expert-slab-ind-table)
      (set! t.closed? #t)
      (when prog
        (do ((l 0 (fx+ l 1))) ((fx>= l t.n-layers))
          (for-each (lambda (v) (when (fx>= (s32vector-ref v l) 0) (gpu-prog-free-buf! prog (s32vector-ref v l)) (s32vector-set! v l -1)))
                    (list t.e2addr-gu-bufs t.e2addr-dn-bufs t.eff-w-bufs)))
        (when (fx>= t.save-x-buf 0) (gpu-prog-free-buf! prog t.save-x-buf) (set! t.save-x-buf -1))
        (expert-slab-coal-ind-close! t.coal-st prog)
        (when (fx>= t.miss-flag-buf 0) (gpu-prog-free-buf! prog t.miss-flag-buf) (set! t.miss-flag-buf -1)))))
  (void))

(def (expert-slab-ind-stats tbl) => :list
  (if (not (expert-slab-ind-table? tbl)) '()
    (using (t tbl :- expert-slab-ind-table)
      `((ind-fast-1cb-hits . ,t.fast-1cb-hits) (ind-fast-1cb-fallbacks . ,t.fast-1cb-fallbacks)
        (ind-superblock-hits . ,t.superblock-hits) (ind-superblock-misses . ,t.superblock-misses)
        (ind-last-miss-layer . ,t.last-miss-layer) (ind-dag-tapes . ,t.dag-tapes)
        (ind-dag-bars-emit . ,t.dag-bars-emit) (ind-dag-bars-saved . ,t.dag-bars-saved)
        (ind-sb-slot-clones . ,(concurrent-table-ref +ind-sb-slot-clones+ tbl 0))))))
