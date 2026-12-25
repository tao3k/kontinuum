;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 32:1 Chained-WR Batched Streaming P/D Handoff over `(actor-protocol +staging-transport)`.
;;; Roofline coalescing + 32:1 chained-WR doorbells + 1-FFI `[64B KWAV|16B prefix|StagingKvCodec.]`
;;; + pooled workbooks + zero-bignum FNV limbs. ZERO C/FFI, ZERO OS mutexes, `< 500` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec staging-kv-encoded-size staging-kv-encode-into!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool slab-pool-acquire! slab-pool-release!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-harvest-budget+ +interconnect-post-defer-doorbell+ +interconnect-status-ok+
                 +interconnect-status-uc-dropped+ +interconnect-status-qp-cap-evict+ +interconnect-status-ring-full+
                 blind-interconnect-endpoint blind-interconnect-endpoint-still-buf
                 interconnect-ep-write-slice! interconnect-ep-post-doorbell! interconnect-ep-read-doorbell-stats)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+ +staging-kind-pd-capsule+ +staging-law3-risk-cap-mnats+
                 staging-select-bucket-class staging-bucket-frame-bytes staging-bucket-max-payload
                 staging-compute-payload-fnv64-limbs staging-pack-capsule-header-limbs!
                 staging-arena-acquire-tx-offset! staging-arena-release-tx-offset!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-ticket-slot oneshot-ticket-acquire! oneshot-ticket-release! oneshot-ticket-harvest-batch!)
        "./objects.ss" "./shannon-roofline-policy.ss" "./ensemble-wire-adapter.ss"
        "./pd-staging-handoff.ss" "./batch-direct-tx.ss")

(export +staging-batch-max-wrs+ (struct-out staging-batch-tx-receipt)
        staging-batch-workbook-pool-stats staging-transport-send-capsule-batch!
        staging-wire-transport-send-encoded-kv-batch! pd-staging-dispatch-kv-batch-handoff!)

(def (%batch-item-risk risk-spec (i : :fixnum)) => :integer
  (if (vector? risk-spec) (:- (##vector-ref risk-spec i) :integer) (:- risk-spec :integer)))
(def (%batch-item-off offs-opt (i : :fixnum)) => :fixnum
  (if (vector? offs-opt) (:- (##vector-ref offs-opt i) :fixnum) 0))
(def (%batch-item-len lens-vec (i : :fixnum)) => :fixnum
  (if (s32vector? lens-vec) (s32vector-ref lens-vec i) (:- (##vector-ref lens-vec i) :fixnum)))

;; Zero-bignum contiguous capsule writer using `(fnv-hi, fnv-lo)` directly.
(def (%batch-write-capsule-limbs!
       (target-ep : blind-interconnect-endpoint) (hdr-bank : :u8vector) (hdr-base : :fixnum)
       (arena-off : :fixnum) (bcls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (fnv-hi : :fixnum) (fnv-lo : :fixnum) (payload-off : :fixnum)) => :boolean
  (let ((sbuf (blind-interconnect-endpoint-still-buf target-ep)))
    (cond
      ((##fx= payload-off +staging-envelope-bytes+)
       (let ((total (##fx+ +staging-envelope-bytes+ payload-len)))
         (and (staging-pack-capsule-header-limbs! payload-u8 0 bcls kind peer-slot payload-len ucan-slot epoch-seq risk-mnats 0 0 fnv-hi fnv-lo 0)
              (if (u8vector? sbuf) (begin (subu8vector-move! payload-u8 0 total sbuf arena-off) #t)
                  (fx= (interconnect-ep-write-slice! target-ep arena-off payload-u8 0 total) 0)))))
      ((u8vector? sbuf)
       (when (##fx> payload-len 0)
         (subu8vector-move! payload-u8 payload-off (##fx+ payload-off payload-len) sbuf (##fx+ arena-off +staging-envelope-bytes+)))
       (staging-pack-capsule-header-limbs! sbuf arena-off bcls kind peer-slot payload-len ucan-slot epoch-seq risk-mnats 0 0 fnv-hi fnv-lo 0))
      (else
       (and (or (##fx= payload-len 0)
                (fx= (interconnect-ep-write-slice! target-ep (##fx+ arena-off +staging-envelope-bytes+) payload-u8 payload-off payload-len) 0))
            (staging-pack-capsule-header-limbs! hdr-bank hdr-base bcls kind peer-slot payload-len ucan-slot epoch-seq risk-mnats 0 0 fnv-hi fnv-lo 0)
            (fx= (interconnect-ep-write-slice! target-ep arena-off hdr-bank hdr-base +staging-envelope-bytes+) 0))))))

;; Pre-validate ALL items before acquiring any slot, ticket, or MMIO doorbell (0 phantom MMIO).
(def (%batch-prevalidate (n : :fixnum) (payloads-vec : :vector) lens-vec offs-opt risk-spec (bcls-out : :s32vector)) => :symbol
  (let lp ((i 0))
    (if (##fx>= i n) 'ok
      (let* ((buf (:- (##vector-ref payloads-vec i) :u8vector)) (plen (%batch-item-len lens-vec i))
             (poff (%batch-item-off offs-opt i)) (bcls (staging-select-bucket-class plen)))
        (cond
          ((or (##fx< bcls 0) (##fx< poff 0) (##fx> (##fx+ poff plen) (##u8vector-length buf))) 'fail-closed-oversize)
          ((> (%batch-item-risk risk-spec i) +staging-law3-risk-cap-mnats+) 'fail-closed-law3)
          (else (s32vector-set! bcls-out i bcls) (lp (##fx+ i 1))))))))

;; Lock-free chunk slot/ticket lease with Herlihy-Shavit cooperative CQE helping.
(def (%batch-lease-chunk-slots! (e : staging-transport-endpoint) (w : staging-batch-workbook) (bcls-all : :s32vector) (base : :fixnum) (k : :fixnum) (max-wait : :fixnum := 256)) => :fixnum
  (let ((leased 0) (geom (staging-transport-endpoint-fast-geometry e)) (tbank (staging-transport-endpoint-ticket-bank e)))
    (let retry ((tries 0))
      (let acq ((j 0))
        (when (##fx< j k)
          (let* ((bcls (s32vector-ref bcls-all (##fx+ base j))) (off (staging-arena-acquire-tx-offset! geom bcls)))
            (when (##fx>= off 0)
              (let ((tkt (oneshot-ticket-acquire! tbank)))
                (if (##fx< tkt 0) (staging-arena-release-tx-offset! geom bcls off)
                  (begin (s32vector-set! (staging-batch-workbook-offs w) j off) (s32vector-set! (staging-batch-workbook-tkts w) j tkt)
                         (s32vector-set! (staging-batch-workbook-flens w) j (staging-bucket-frame-bytes bcls))
                         (##u8vector-set! (staging-batch-workbook-tkt-act w) j 1)
                         (set! leased (##fx+ j 1)) (acq (##fx+ j 1)))))))))
      (when (and (##fx= leased 0) (##fx< tries max-wait))
        (when (##fx= (##fxand tries 7) 7)
          (oneshot-ticket-harvest-batch! tbank (staging-transport-endpoint-fast-harvest-fn e) +interconnect-max-harvest-budget+))
        (thread-yield!) (retry (##fx+ tries 1))))
    leased))

(def (%batch-release-chunk-slots! (e : staging-transport-endpoint) (w : staging-batch-workbook) (bcls-all : :s32vector) (base : :fixnum) (leased : :fixnum)) => :void
  (let ((offs (staging-batch-workbook-offs w)) (tkts (staging-batch-workbook-tkts w)) (act (staging-batch-workbook-tkt-act w)))
    (let rel ((j 0))
      (when (##fx< j leased)
        (let ((off (s32vector-ref offs j)))
          (when (##fx>= off 0)
            (staging-arena-release-tx-offset! (staging-transport-endpoint-fast-geometry e) (s32vector-ref bcls-all (##fx+ base j)) off)
            (s32vector-set! offs j -1)))
        (when (##fx= (##u8vector-ref act j) 1)
          (oneshot-ticket-release! (staging-transport-endpoint-ticket-bank e) (s32vector-ref tkts j))
          (##u8vector-set! act j 0))
        (rel (##fx+ j 1)))))
  (void))

;; 32:1 chained-WR doorbell post + bounded CQE harvest; returns `(values fast-delta rej-delta harv-delta)`.
(def (%batch-post-and-harvest-leased!
       (e : staging-transport-endpoint) (w : staging-batch-workbook) (bcls-all : :s32vector)
       (base : :fixnum) (leased : :fixnum) (peer-slot : :fixnum) (eseq0 : :integer)
       (collect-receipts? : :boolean) (rcpts : :vector) out-offs-opt out-flens-opt (out-base : :fixnum))
  (using ((ep e :- staging-transport-endpoint) (wb w :- staging-batch-workbook))
    (let ((posted 0) (fast-d 0) (rej-d 0) (harv-d 0))
      (let plp ((j 0))
        (when (##fx< j leased)
          (let* ((bcls  (s32vector-ref bcls-all (##fx+ base j)))
                 (flags (if (##fx< j (##fx- leased 1)) (##fxior bcls +interconnect-post-defer-doorbell+) bcls))
                 (rc    (interconnect-ep-post-doorbell! ep.fast-ep flags peer-slot (s32vector-ref wb.offs j) (s32vector-ref wb.flens j) (s32vector-ref wb.tkts j))))
            (if (##fx= rc +interconnect-status-ok+)
              (begin (set! posted (##fx+ posted 1)) (plp (##fx+ j 1)))
              (let ((deflect? (or (##fx= rc +interconnect-status-qp-cap-evict+) (##fx= rc +interconnect-status-ring-full+))))
                (when deflect? (atomic-fxbox-fetch-add! ep.ip-deflect-qp-af 1 (memory-order relaxed)))
                (let rtk ((m j))
                  (when (##fx< m leased)
                    (when (##fx= (##u8vector-ref wb.tkt-act m) 1)
                      (oneshot-ticket-release! ep.ticket-bank (s32vector-ref wb.tkts m))
                      (##u8vector-set! wb.tkt-act m 0))
                    (##u8vector-set! wb.done m (if deflect? 3 2))
                    (when (not deflect?)
                      (atomic-fxbox-fetch-add! ep.integrity-rej-af 1 (memory-order relaxed))
                      (when collect-receipts?
                        (##vector-set! rcpts (##fx+ base m)
                          (make-staging-tx-receipt 'fail-closed-integrity 'rejected (s32vector-ref bcls-all (##fx+ base m))
                            (s32vector-ref wb.offs m) (s32vector-ref wb.flens m) (+ eseq0 base m))))
                      (set! rej-d (##fx+ rej-d 1)))
                    (rtk (##fx+ m 1)))))))))
      (when (##fx> posted 0)
        (set! harv-d (%batch-await-all-tickets! ep.ticket-bank ep.fast-harvest-fn wb.tkts posted wb.cqes wb.tkt-act))
        (let rlp ((j 0))
          (when (##fx< j posted)
            (let* ((idx (##fx+ base j)) (cqe (s32vector-ref wb.cqes j)) (bcls (s32vector-ref bcls-all idx)))
              (cond
                ((##fx= cqe +interconnect-status-ok+)
                 (atomic-fxbox-fetch-add! ep.fast-tx-af 1 (memory-order relaxed))
                 (##u8vector-set! wb.done j 1)
                 (when (and (s32vector? out-offs-opt) (s32vector? out-flens-opt))
                   (s32vector-set! (:- out-offs-opt :s32vector) (##fx+ out-base idx) (s32vector-ref wb.offs j))
                   (s32vector-set! (:- out-flens-opt :s32vector) (##fx+ out-base idx) (s32vector-ref wb.flens j)))
                 (when collect-receipts?
                   (##vector-set! rcpts idx
                     (make-staging-tx-receipt 'ok-fast 'fast-ring bcls (s32vector-ref wb.offs j) (s32vector-ref wb.flens j) (+ eseq0 idx))))
                 (set! fast-d (##fx+ fast-d 1)))
                ((##fx= cqe +interconnect-status-uc-dropped+)
                 (atomic-fxbox-fetch-add! ep.ip-escape-uc-af 1 (memory-order relaxed))
                 (##u8vector-set! wb.done j 4))
                (else
                 (atomic-fxbox-fetch-add! ep.integrity-rej-af 1 (memory-order relaxed))
                 (##u8vector-set! wb.done j 2)
                 (when collect-receipts?
                   (##vector-set! rcpts idx
                     (make-staging-tx-receipt 'fail-closed-integrity 'rejected bcls (s32vector-ref wb.offs j) (s32vector-ref wb.flens j) (+ eseq0 idx))))
                 (set! rej-d (##fx+ rej-d 1)))))
            (rlp (##fx+ j 1)))))
      (values fast-d rej-d harv-d))))

;; Lock-free 32:1 chained-WR capsule batch transmitter (pooled workbook + 0-bignum FNV limbs).
(def (staging-transport-send-capsule-batch!
       (ep : staging-transport-endpoint)
       (kind : :fixnum) (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq-base : :integer) (risk-spec : :t)
       (payloads-vec : :vector) (lens-vec : :t)
       (payload-offs-opt : :t := #f)
       (chunk-cap : :fixnum := +staging-batch-max-wrs+)
       (count-opt : :fixnum := -1) (collect-receipts? : :boolean := #t)
       (out-offs-opt : :t := #f) (out-flens-opt : :t := #f) (out-base : :fixnum := 0)) => staging-batch-tx-receipt
  (using (e ep :- staging-transport-endpoint)
    (let* ((n     (if (fx>= count-opt 0) (fxmin count-opt (vector-length payloads-vec)) (vector-length payloads-vec)))
           (cap   (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
           (rcpts (if collect-receipts? (make-vector (fxmax 0 n) #f) '#())))
      (if (fx<= n 0)
        (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 rcpts)
        (let ((wb (%acquire-batch-workbook!)))
          (atomic-fxbox-fetch-add! %batch-inflight-af 1 (memory-order relaxed))
          (with-cleanup-fast
            (begin (atomic-fxbox-fetch-add! %batch-inflight-af -1 (memory-order relaxed)) (%release-batch-workbook! wb))
            (using (w wb :- staging-batch-workbook)
              (let* ((bcls-all (if (fx<= n 32) w.bcls (make-s32vector n -1)))
                     (pre-st   (%batch-prevalidate n payloads-vec lens-vec payload-offs-opt risk-spec bcls-all)))
                (cond
                  ((eq? pre-st 'fail-closed-law3)
                   (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
                   (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 rcpts))
                  ((eq? pre-st 'fail-closed-oversize)
                   (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                   (make-staging-batch-tx-receipt 'fail-closed-oversize n 0 0 0 0 0 0 0 0 rcpts))
                  (else
                   (let-values (((db0 wr0 _cf0) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                     (let ((fast-cnt 0) (esc-cnt 0) (rej-cnt 0) (harv-q 0) (wire-tot 0))
                       (let chunk-lp ((base 0) (hashed 0))
                         (when (##fx< base n)
                           (let* ((eff-cap (%batch-effective-chunk-cap e.fast-geometry (s32vector-ref bcls-all base) cap))
                                  (k (fxmin eff-cap (fx- n base)))
                                  (chunk-bytes 0))
                             (let plp0 ((j 0))
                               (when (##fx< j k)
                                 (when (##fx>= j hashed)
                                   (set! chunk-bytes (##fx+ chunk-bytes (%batch-item-len lens-vec (##fx+ base j)))))
                                 (s32vector-set! w.offs j -1) (s32vector-set! w.tkts j -1)
                                 (s32vector-set! w.cqes j -1) (##u8vector-set! w.tkt-act j 0)
                                 (##u8vector-set! w.done j 0) (plp0 (##fx+ j 1))))
                             (set! wire-tot (##fx+ wire-tot chunk-bytes))
                             (when (##fx< hashed k)
                               (let ((hash-slice!
                                       (lambda (s e-idx)
                                         (let hlp ((j (##fx+ hashed s)))
                                           (when (##fx< j (##fx+ hashed e-idx))
                                             (let* ((idx (##fx+ base j)) (plen (%batch-item-len lens-vec idx))
                                                    (poff (%batch-item-off payload-offs-opt idx)))
                                               (let-values (((hi lo)
                                                             (staging-compute-payload-fnv64-limbs
                                                               (:- (##vector-ref payloads-vec idx) :u8vector) poff plen)))
                                                 (u32vector-set! w.fnv-hi j hi) (u32vector-set! w.fnv-lo j lo)))
                                             (hlp (##fx+ j 1)))))))
                                 (if (##fx>= chunk-bytes +batch-smp-min-bytes+) (%batch-run-smp-slices! (##fx- k hashed) hash-slice!) (hash-slice! 0 (##fx- k hashed)))))
                             (let ((leased 0))
                               (with-cleanup-fast
                                 (%batch-release-chunk-slots! ep wb bcls-all base leased)
                                 (set! leased (%batch-lease-chunk-slots! ep wb bcls-all base k))
                                 (when (##fx> leased 0)
                                   (let wlp ((j 0))
                                     (when (##fx< j leased)
                                       (let* ((idx (##fx+ base j)) (tkt (s32vector-ref w.tkts j)))
                                         (%batch-write-capsule-limbs!
                                           e.fast-ep e.hdr-scratch-bank (##fxarithmetic-shift-left (oneshot-ticket-slot tkt) 6)
                                           (s32vector-ref w.offs j) (s32vector-ref bcls-all idx) kind peer-slot
                                           ucan-slot (+ epoch-seq-base idx) (%batch-item-risk risk-spec idx)
                                           (:- (##vector-ref payloads-vec idx) :u8vector) (%batch-item-len lens-vec idx)
                                           (u32vector-ref w.fnv-hi j) (u32vector-ref w.fnv-lo j)
                                           (%batch-item-off payload-offs-opt idx))
                                         (wlp (##fx+ j 1)))))
                                   (let-values (((fd rd hd) (%batch-post-and-harvest-leased! ep wb bcls-all base leased peer-slot epoch-seq-base collect-receipts? rcpts out-offs-opt out-flens-opt out-base)))
                                     (set! fast-cnt (##fx+ fast-cnt fd)) (set! rej-cnt (##fx+ rej-cnt rd)) (set! harv-q (##fx+ harv-q hd)))))
                               (let ((step (if (##fx> leased 0) leased k)))
                                 (let flp ((j 0))
                                   (when (##fx< j step)
                                     (let ((ds (##u8vector-ref w.done j)))
                                       (when (or (##fx= ds 0) (##fx= ds 3) (##fx= ds 4))
                                         (let* ((idx (##fx+ base j))
                                                (fnv (%u32-limbs->u64 (u32vector-ref w.fnv-hi j) (u32vector-ref w.fnv-lo j)))
                                                (r   (staging-transport-send-via-ip-escape!
                                                       ep (s32vector-ref bcls-all idx) kind peer-slot ucan-slot (+ epoch-seq-base idx)
                                                       (%batch-item-risk risk-spec idx)
                                                       (:- (##vector-ref payloads-vec idx) :u8vector)
                                                       (%batch-item-len lens-vec idx) fnv 0 0
                                                       (if (##fx= ds 4) 'ok-ip-escaped 'ok-ip-deflected)
                                                       (%batch-item-off payload-offs-opt idx))))
                                           (when collect-receipts? (##vector-set! rcpts idx r))
                                           (if (eq? (staging-tx-receipt-route r) 'ip-escape)
                                             (set! esc-cnt (##fx+ esc-cnt 1))
                                             (set! rej-cnt (##fx+ rej-cnt 1))))))
                                     (flp (##fx+ j 1))))
                                 (let ((rem (##fx- k step)))
                                   (when (##fx> rem 0)
                                     (let sh ((i 0))
                                       (when (##fx< i rem)
                                         (u32vector-set! w.fnv-hi i (u32vector-ref w.fnv-hi (##fx+ step i)))
                                         (u32vector-set! w.fnv-lo i (u32vector-ref w.fnv-lo (##fx+ step i)))
                                         (sh (##fx+ i 1)))))
                                   (chunk-lp (##fx+ base step) rem))))))
                       (let-values (((db1 wr1 _cf1) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                         (let ((st (cond
                                     ((fx> rej-cnt 0) 'fail-closed-integrity)
                                     ((and (fx= fast-cnt n) (fx= esc-cnt 0)) 'ok-chained-fast)
                                     ((fx= fast-cnt 0) 'ok-ip-escape)
                                     (else 'ok-mixed-escape))))
                           (make-staging-batch-tx-receipt
                             st n fast-cnt esc-cnt
                             (fxmax 0 (fx- db1 db0)) (fxmax 0 (fx- wr1 wr0))
                             harv-q wire-tot wire-tot 0 rcpts))))))))))))))))

;; Encode `1..N` EMUU-KV slabs into pooled 1-FFI contiguous scratch buffers & stream 32:1.
(def (staging-wire-transport-send-encoded-kv-batch!
       (tr : staging-ensemble-wire-transport) (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx-base : :fixnum) (stratum : :symbol) (slabs-vec : :vector)
       (risk-mnats : :integer := 0) (peer-slot-override : :t := #f) (chunk-cap : :fixnum := +staging-batch-max-wrs+)
       (collect-receipts? : :boolean := #t) (out-offs-opt : :t := #f) (out-flens-opt : :t := #f) (count-opt : :fixnum := -1)
       (src-offs-opt : :t := #f) (src-len-opt : :fixnum := -1) (post-encode-verify-fn : :t := #f)
       (on-fast-chunk-ready : :t := #f)) => staging-batch-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let ((n (if (fx>= count-opt 0) (fxmin count-opt (vector-length slabs-vec)) (vector-length slabs-vec))))
      (cond
        ((fx<= n 0) (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 '#()))
        ((> risk-mnats +staging-law3-risk-cap-mnats+)
         (atomic-fxbox-fetch-add! (staging-transport-endpoint-law3-reject-af t.staging-ep) 1 (memory-order relaxed))
         (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 (if collect-receipts? (make-vector n #f) '#())))
        (else
         (let ((sbuf (blind-interconnect-endpoint-still-buf (staging-transport-endpoint-fast-ep t.staging-ep))))
           (if (u8vector? sbuf)
             (%batch-send-encoded-kv-direct-sbuf!
               tr (:- sbuf :u8vector) n peer-did tag stream-id block-idx-base stratum slabs-vec
               risk-mnats peer-slot-override chunk-cap collect-receipts? out-offs-opt out-flens-opt
               src-offs-opt src-len-opt post-encode-verify-fn on-fast-chunk-ready)
             ;; Single-workbook L1-hot fused C11 `mmap` TX: encode -> Seqlock fence -> FNV-64 + KWAV pack -> 1-FFI write -> 32:1 doorbell.
             (using (e t.staging-ep :- staging-transport-endpoint)
               (let ((wb (%acquire-batch-workbook!)))
                 (atomic-fxbox-fetch-add! %batch-inflight-af 1 (memory-order relaxed))
                 (with-cleanup-fast
                   (begin (atomic-fxbox-fetch-add! %batch-inflight-af -1 (memory-order relaxed)) (%release-batch-workbook! wb))
                   (using (w wb :- staging-batch-workbook)
                     (let* ((has-so?  (and (s32vector? src-offs-opt) (fx>= src-len-opt 0)))
                            (bcls-all (if (fx<= n 32) w.bcls (make-s32vector n -1)))
                            (all-r    (if collect-receipts? (make-vector n #f) '#()))
                            (oversize?
                             (let vlp0 ((i 0))
                               (if (##fx>= i n) #f
                                 (let* ((rlen (if has-so? src-len-opt (##u8vector-length (:- (##vector-ref slabs-vec i) :u8vector))))
                                        (bcls (staging-select-bucket-class (##fx+ +staging-raw-slab-prefix-bytes+ (staging-kv-encoded-size stratum rlen)))))
                                   (if (##fx< bcls 0) #t (begin (s32vector-set! bcls-all i bcls) (vlp0 (##fx+ i 1)))))))))
                       (if oversize?
                         (begin
                           (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                           (make-staging-batch-tx-receipt 'fail-closed-oversize n 0 0 0 0 0 0 0 0 all-r))
                         (let* ((slot   (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
                                          (:- peer-slot-override :fixnum) (staging-wire-transport-peer-slot tr peer-did)))
                                (thash  (%batch-tag-hash32 tag))
                                (eseq0  (atomic-fxbox-fetch-add! t.epoch-seq-af n (memory-order acquire-release)))
                                (cap    (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
                                (quant? (and (memq stratum '(active calm ultra-calm)) #t)))
                           (let-values (((db0 wr0 _cf0) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                             (let ((fast-cnt 0) (esc-cnt 0) (rej-cnt 0) (harv-q 0) (raw-tot 0) (wire-tot 0) (seqlock-abort? #f) (cb-abort? #f))
                               (let chunk-lp ((base 0))
                                 (when (and (##fx< base n) (not seqlock-abort?) (not cb-abort?))
                                   (let* ((eff-cap (%batch-effective-chunk-cap e.fast-geometry (s32vector-ref bcls-all base) cap))
                                          (k (fxmin eff-cap (fx- n base)))
                                          (raw-chunk 0) (chunk-bytes 0))
                                     (with-cleanup-fast
                                       (let rel ((j 0))
                                         (when (##fx< j k)
                                           (when (and (##fx= (##u8vector-ref w.pld j) 1) (u8vector? (##vector-ref w.bufs j)))
                                             (slab-pool-release! t.tx-scratch-pool (:- (##vector-ref w.bufs j) :u8vector))
                                             (##u8vector-set! w.pld j 0))
                                           (##vector-set! w.bufs j #f) (rel (##fx+ j 1))))
                                       (let alp ((j 0))
                                         (when (##fx< j k)
                                           (let* ((slab (:- (##vector-ref slabs-vec (##fx+ base j)) :u8vector))
                                                  (rlen (if has-so? src-len-opt (##u8vector-length slab)))
                                                  (need (##fx+ +staging-envelope-bytes+ (##fx+ +staging-raw-slab-prefix-bytes+ (staging-kv-encoded-size stratum rlen)))))
                                             (set! raw-chunk (##fx+ raw-chunk rlen)) (##u8vector-set! w.pld j 0)
                                             (s32vector-set! w.offs j -1) (s32vector-set! w.tkts j -1) (s32vector-set! w.cqes j -1)
                                             (##u8vector-set! w.tkt-act j 0) (##u8vector-set! w.done j 0) (s32vector-set! w.lens j -1)
                                             (if (##fx<= need +batch-b0-frame-bytes+)
                                               (##vector-set! w.bufs j (%wb-b0-buf! wb j))
                                               (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool need)))
                                                 (##vector-set! w.bufs j buf) (when pooled? (##u8vector-set! w.pld j 1)))))
                                           (alp (##fx+ j 1))))
                                       ;; Stage 1: L1-hot encode -> 16B prefix.
                                       (let ((enc-slice!
                                               (lambda (s e-idx)
                                                 (let elp ((j s))
                                                   (when (##fx< j e-idx)
                                                     (let* ((idx  (##fx+ base j))
                                                            (slab (:- (##vector-ref slabs-vec idx) :u8vector))
                                                            (soff (if has-so? (s32vector-ref (:- src-offs-opt :s32vector) idx) 0))
                                                            (rlen (if has-so? src-len-opt (##u8vector-length slab)))
                                                            (buf  (:- (##vector-ref w.bufs j) :u8vector))
                                                            (written (staging-kv-encode-into! stratum slab soff rlen buf (##fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+))))
                                                       (when (##fx>= written 0)
                                                         (%batch-stamp-slab-prefix! buf +staging-envelope-bytes+ stream-id (##fx+ block-idx-base idx) thash written)
                                                         (s32vector-set! w.lens j (##fx+ +staging-raw-slab-prefix-bytes+ written))))
                                                     (elp (##fx+ j 1)))))))
                                         (if (and quant? (##fx>= raw-chunk +batch-smp-quant-min-bytes+))
                                           (%batch-run-smp-slices! k enc-slice!) (enc-slice! 0 k)))
                                       ;; Stage 2: Fail-Closed Pre-Post Seqlock fence BEFORE FNV/KWAV/TX lease/doorbell!
                                       (if (and (procedure? post-encode-verify-fn) (not (post-encode-verify-fn)))
                                         (set! seqlock-abort? #t)
                                         (begin
                                           (set! raw-tot (##fx+ raw-tot raw-chunk))
                                           (let vlp ((j 0))
                                             (when (##fx< j k)
                                               (let* ((plen (s32vector-ref w.lens j))
                                                      (mpay (staging-bucket-max-payload (s32vector-ref bcls-all (##fx+ base j)))))
                                                 (when (or (##fx< plen +staging-raw-slab-prefix-bytes+) (##fx> plen mpay))
                                                   (error "staging-wire-transport-send-encoded-kv-batch!: encode failed" stratum j plen mpay))
                                                 (set! wire-tot (##fx+ wire-tot (##fx- plen +staging-raw-slab-prefix-bytes+)))
                                                 (set! chunk-bytes (##fx+ chunk-bytes plen)))
                                               (vlp (##fx+ j 1))))
                                           ;; Stage 3: L1-hot FNV-64 + 64B KWAV pack directly into `buf[0..63]`.
                                           (let ((seal-slice!
                                                   (lambda (s e-idx)
                                                     (let slp ((j s))
                                                       (when (##fx< j e-idx)
                                                         (let* ((idx  (##fx+ base j))
                                                                (buf  (:- (##vector-ref w.bufs j) :u8vector))
                                                                (plen (s32vector-ref w.lens j)))
                                                           (let-values (((hi lo) (staging-compute-payload-fnv64-limbs buf +staging-envelope-bytes+ plen)))
                                                             (u32vector-set! w.fnv-hi j hi) (u32vector-set! w.fnv-lo j lo)
                                                             (staging-pack-capsule-header-limbs!
                                                               buf 0 (s32vector-ref bcls-all idx) +staging-kind-pd-capsule+
                                                               slot plen 1 (+ eseq0 idx) risk-mnats 0 0 hi lo 0)))
                                                         (slp (##fx+ j 1)))))))
                                             (if (##fx>= chunk-bytes +batch-smp-min-bytes+) (%batch-run-smp-slices! k seal-slice!) (seal-slice! 0 k)))
                                           ;; Stage 4: Lease TX offsets + tickets (with cooperative helping), 1-FFI write, 32:1 doorbell, harvest, direct IP-escape.
                                           (let ((leased 0) (cb? (procedure? on-fast-chunk-ready)))
                                             (with-cleanup-fast
                                               (%batch-release-chunk-slots! t.staging-ep wb bcls-all base leased)
                                               (set! leased (%batch-lease-chunk-slots! t.staging-ep wb bcls-all base k (if cb? +batch-coop-max-yields+ 256)))
                                               (when (##fx> leased 0)
                                                 (let wlp ((j 0))
                                                   (when (##fx< j leased)
                                                     (interconnect-ep-write-slice!
                                                       e.fast-ep (s32vector-ref w.offs j) (:- (##vector-ref w.bufs j) :u8vector)
                                                       0 (##fx+ +staging-envelope-bytes+ (s32vector-ref w.lens j)))
                                                     (wlp (##fx+ j 1))))
                                                 (let-values (((fd rd hd) (%batch-post-and-harvest-leased! t.staging-ep wb bcls-all base leased slot eseq0 collect-receipts? all-r out-offs-opt out-flens-opt 0)))
                                                   (set! fast-cnt (##fx+ fast-cnt fd)) (set! rej-cnt (##fx+ rej-cnt rd)) (set! harv-q (##fx+ harv-q hd))
                                                   (when (and cb? (##fx= fd leased) (##fx= rd 0))
                                                     (unless (on-fast-chunk-ready base leased w.offs w.flens) (set! cb-abort? #t))))))
                                             (if (and cb? (##fx= leased 0))
                                               (set! cb-abort? #t)
                                               (let ((step (if (##fx> leased 0) leased k)))
                                                 (let flp ((j 0))
                                                   (when (##fx< j step)
                                                     (let ((ds (##u8vector-ref w.done j)))
                                                       (when (or (##fx= ds 0) (##fx= ds 3) (##fx= ds 4))
                                                         (let* ((idx (##fx+ base j))
                                                                (fnv (%u32-limbs->u64 (u32vector-ref w.fnv-hi j) (u32vector-ref w.fnv-lo j)))
                                                                (r   (staging-transport-send-via-ip-escape!
                                                                       t.staging-ep (s32vector-ref bcls-all idx) +staging-kind-pd-capsule+
                                                                       slot 1 (+ eseq0 idx) risk-mnats (:- (##vector-ref w.bufs j) :u8vector)
                                                                       (s32vector-ref w.lens j) fnv 0 0
                                                                       (if (##fx= ds 4) 'ok-ip-escaped 'ok-ip-deflected) +staging-envelope-bytes+)))
                                                           (when collect-receipts? (##vector-set! all-r idx r))
                                                           (if (eq? (staging-tx-receipt-route r) 'ip-escape)
                                                             (set! esc-cnt (##fx+ esc-cnt 1)) (set! rej-cnt (##fx+ rej-cnt 1))))))
                                                     (flp (##fx+ j 1))))
                                                 (set! k step)))))))
                                     (unless (or seqlock-abort? cb-abort?) (chunk-lp (##fx+ base k))))))
                               (let-values (((db1 wr1 _cf1) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                                 (let ((ok-blocks (fx+ fast-cnt esc-cnt)))
                                   (when (and (not seqlock-abort?) (not cb-abort?) (fx> ok-blocks 0))
                                     (atomic-fxbox-fetch-add! t.raw-slabs-sent-af ok-blocks (memory-order relaxed))
                                     (when (and collect-receipts? (fx> (vector-length all-r) 0))
                                       (let ((last-r (vector-ref all-r (fx- n 1))))
                                         (when last-r (atomic-box-set! t.last-receipt-ab last-r (memory-order release))))))
                                   (make-staging-batch-tx-receipt
                                     (cond
                                       (seqlock-abort? 'fail-closed-seqlock-retry)
                                       (cb-abort? 'fail-closed-rx-callback)
                                       ((fx> rej-cnt 0) 'fail-closed-integrity)
                                       ((and (fx= fast-cnt n) (fx= esc-cnt 0)) 'ok-chained-fast)
                                       ((fx= fast-cnt 0) 'ok-ip-escape)
                                       (else 'ok-mixed-escape))
                                     n fast-cnt esc-cnt
                                     (fxmax 0 (fx- db1 db0)) (fxmax 0 (fx- wr1 wr0))
                                     harv-q raw-tot wire-tot (fxmax 0 (fx- raw-tot wire-tot)) all-r)))))))))))))))))))

;; Shannon x Roofline guided multi-block P/D KV handoff (`'coalesce-batch -> 32:1` vs `'direct-post -> 1:1`).
(def (pd-staging-dispatch-kv-batch-handoff!
       (coord : :t) (peer-did : :string) (actor-name : :string) (block-idx-base : :fixnum)
       (slabs-vec : :vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer := 1000000) (latency-us : :flonum := 10.0) (achieved-gb-s : :flonum := 4.0)
       (peer-slot-override : :t := #f) (congestion-level : :fixnum := 0)
       (max-batch-wrs : :fixnum := +staging-batch-max-wrs+) (collect-receipts? : :boolean := #f)
       (out-offs-opt : :t := #f) (out-flens-opt : :t := #f) (count-opt : :fixnum := -1)
       (src-offs-opt : :t := #f) (src-len-opt : :fixnum := -1) (post-encode-verify-fn : :t := #f)
       (on-fast-chunk-ready : :t := #f)) => staging-batch-tx-receipt
  (unless (pd-staging-handoff-coordinator? coord)
    (error "pd-staging-dispatch-kv-batch-handoff!: expected pd-staging-handoff-coordinator" coord))
  (let ((n (if (fx>= count-opt 0) (fxmin count-opt (vector-length slabs-vec)) (vector-length slabs-vec))))
    (if (fx<= n 0)
      (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 '#())
      (let* ((tr (pd-staging-handoff-coordinator-transport coord))
             (pol (staging-ensemble-wire-transport-policy tr))
             (sbytes (if (fx>= src-len-opt 0) src-len-opt (u8vector-length (:- (vector-ref slabs-vec 0) :u8vector))))
             (plan (staging-shannon-select-plan pol raw-floor-q16 fresh? live-h-mbits margin-milli sbytes risk-mnats congestion-level: congestion-level))
             (roof (staging-roofline-evaluate pol flops (fx* (staging-framing-plan-effective-payload-bytes plan) n) latency-us achieved-gb-s)))
        (cond
          ((fx< (staging-framing-plan-bucket-class plan) 0) (make-staging-batch-tx-receipt 'fail-closed-oversize n 0 0 0 0 0 0 0 0 '#()))
          ((not (staging-framing-plan-admitted-by-law3? plan))
           (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-law3-rejects-af coord) 1 (memory-order acquire-release))
           (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 '#()))
          (else
           (let* ((sid   (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-stream-id-af coord) 1 (memory-order relaxed)))
                  (chunk (if (eq? (staging-roofline-decision-dispatch-mode roof) 'coalesce-batch) (fxmax 1 (fxmin +staging-batch-max-wrs+ max-batch-wrs)) 1))
                  (br    (staging-wire-transport-send-encoded-kv-batch!
                           tr peer-did actor-name "pd-delta-kv-batch" sid block-idx-base
                           (staging-framing-plan-stratum plan) slabs-vec risk-mnats peer-slot-override chunk
                           collect-receipts? out-offs-opt out-flens-opt n src-offs-opt src-len-opt post-encode-verify-fn
                           on-fast-chunk-ready))
                  (ok-n  (fx+ (staging-batch-tx-receipt-fast-blocks br) (staging-batch-tx-receipt-ip-escaped-blocks br)))
                  (saved (staging-batch-tx-receipt-shannon-bytes-saved br)))
             (when (fx> ok-n 0) (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-handoffs-ok-af coord) ok-n (memory-order relaxed)))
             (when (fx> saved 0) (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-bytes-saved-af coord) saved (memory-order relaxed)))
             br)))))))
