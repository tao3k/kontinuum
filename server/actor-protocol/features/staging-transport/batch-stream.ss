;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 32:1 Chained-WR Batched Streaming P/D Handoff over `(actor-protocol +staging-transport)`.
;;;
;;; Fuses Roofline coalescing (`StagingShannonRooflinePolicy.`), C11 `KONT_IC_POST_DEFER_DOORBELL`
;;; 32:1 chained-WR doorbells, 1-FFI contiguous `[64B KWAV | 16B prefix | StagingKvCodec.]` framing,
;;; lock-free pooled 32-slot batch workbooks, and zero-bignum `(fnv-hi, fnv-lo)` sealing.
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, ZERO `thread-sleep!`, `< 500` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-string)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec staging-kv-encoded-size staging-kv-encode-into!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool slab-pool-acquire! slab-pool-release!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-harvest-budget+ +interconnect-post-defer-doorbell+ +interconnect-status-ok+
                 +interconnect-status-uc-dropped+ +interconnect-status-qp-cap-evict+ +interconnect-status-ring-full+
                 blind-interconnect-endpoint blind-interconnect-endpoint-still-buf
                 interconnect-ep-write-slice! interconnect-ep-post-doorbell! interconnect-ep-read-doorbell-stats)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+ +staging-kind-pd-capsule+ +staging-law3-risk-cap-mnats+
                 staging-select-bucket-class staging-bucket-frame-bytes staging-compute-payload-fnv64-limbs
                 staging-pack-capsule-header-limbs! staging-arena-acquire-tx-offset! staging-arena-release-tx-offset!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-io-ticket-bank oneshot-ticket-slot oneshot-ticket-acquire!
                 oneshot-ticket-consume-status! oneshot-ticket-release! oneshot-ticket-harvest-batch!)
        "./objects.ss" "./shannon-roofline-policy.ss" "./ensemble-wire-adapter.ss" "./pd-staging-handoff.ss")

(export +staging-batch-max-wrs+ (struct-out staging-batch-tx-receipt)
        staging-batch-workbook-pool-stats staging-transport-send-capsule-batch!
        staging-wire-transport-send-encoded-kv-batch! pd-staging-dispatch-kv-batch-handoff!)

(def (%batch-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def +staging-batch-max-wrs+ 32) (def +batch-coop-max-yields+ 65536)
(def +batch-workbook-pool-cap+ (%batch-pow2-cap (fx* 2 (##current-vm-processor-count)) 8 128)) (def +batch-workbook-pool-mask+ (fx- +batch-workbook-pool-cap+ 1))
(defstruct staging-batch-tx-receipt
  ((status : :symbol) (blocks-total : :fixnum) (fast-blocks : :fixnum) (ip-escaped-blocks : :fixnum)
   (doorbells-rung : :fixnum) (wrs-posted : :fixnum) (harvest-quanta : :fixnum) (raw-bytes-total : :fixnum)
   (wire-bytes-total : :fixnum) (shannon-bytes-saved : :fixnum) (receipts : :vector))
  id: tao3k/kontinuum#staging-batch-tx-receipt final: #t)
(defstruct staging-batch-workbook
  ((bcls : :s32vector) (offs : :s32vector) (tkts : :s32vector) (flens : :s32vector)
   (cqes : :s32vector) (tkt-act : :u8vector) (fnv-hi : :u32vector) (fnv-lo : :u32vector)
   (bufs : :vector) (pld : :u8vector) (lens : :s32vector) (poffs : :vector) (done : :u8vector) (pool-slot : :fixnum))
  id: tao3k/kontinuum#staging-batch-workbook final: #t)
(def (%new-batch-workbook (slot : :fixnum := -1)) => staging-batch-workbook
  (make-staging-batch-workbook
    (make-s32vector 32 -1) (make-s32vector 32 -1) (make-s32vector 32 -1) (make-s32vector 32 0)
    (make-s32vector 32 -1) (make-u8vector 32 0) (make-u32vector 32 0) (make-u32vector 32 0)
    (make-vector 32 #f) (make-u8vector 32 0) (make-s32vector 32 0) (make-vector 32 +staging-envelope-bytes+) (make-u8vector 32 0) slot))
(def %wb-slots (make-vector +batch-workbook-pool-cap+ #f)) (def %wb-busy (make-vector +batch-workbook-pool-cap+ #f))
(let ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8))))
  (let init-wb ((i 0))
    (when (fx< i +batch-workbook-pool-cap+)
      (let* ((cell (##still-copy (make-vector clw 0))) (b (##still-copy (make-atomic-fxbox 0))))
        (##unchecked-structure-set! b cell 1 #f #f) (vector-set! %wb-busy i (:- b AtomicFxBox)))
      (init-wb (fx+ i 1)))))
(def %wb-hits-af (make-atomic-fxbox 0)) (def %wb-misses-af (make-atomic-fxbox 0))
(def %batch-smp-active-af (make-atomic-fxbox 0)) (def %batch-inflight-af (make-atomic-fxbox 0))

(def (%batch-run-smp-slices! (k : :fixnum) (slice-fn : :procedure)) => :void
  (let ((procs (##current-vm-processor-count)))
    (if (and (##fx>= procs 2) (##fx>= k 16) (##fx<= (atomic-fxbox-ref %batch-inflight-af (memory-order acquire)) 1)
             (##fx= (atomic-fxbox-compare-and-swap! %batch-smp-active-af 0 1 (memory-order acquire-release)) 0))
      (with-cleanup-fast (atomic-fxbox-set! %batch-smp-active-af 0 (memory-order release))
        (let* ((nw (fxmin 4 procs)) (ts (make-vector (##fx- nw 1) #f)))
          (let sp ((w 1)) (when (##fx< w nw) (##vector-set! ts (##fx- w 1) (spawn slice-fn (##fxquotient (##fx* w k) nw) (##fxquotient (##fx* (##fx+ w 1) k) nw))) (sp (##fx+ w 1))))
          (slice-fn 0 (##fxquotient k nw))
          (let jn ((i 0)) (when (##fx< i (##fx- nw 1)) (thread-join! (##vector-ref ts i)) (jn (##fx+ i 1))))))
      (slice-fn 0 k))) (void))

;; Lock-free 32-slot 128B-isolated thread-hash-striped workbook pool (0 `LFQueue` alloc/CAS contention).
(def (%acquire-batch-workbook!) => staging-batch-workbook
  (let ((start (##fxand (:- (eq?-hash (current-thread)) :fixnum) +batch-workbook-pool-mask+)))
    (let scan ((step 0)) => staging-batch-workbook
      (if (##fx>= step +batch-workbook-pool-cap+)
        (begin (atomic-fxbox-fetch-add! %wb-misses-af 1 (memory-order relaxed)) (%new-batch-workbook -1))
        (let* ((idx (##fxand (##fx+ start step) +batch-workbook-pool-mask+)) (bf (:- (##vector-ref %wb-busy idx) AtomicFxBox)))
          (if (##fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
            (let ((cur (##vector-ref %wb-slots idx)))
              (if (staging-batch-workbook? cur)
                (begin (atomic-fxbox-fetch-add! %wb-hits-af 1 (memory-order relaxed)) (:- cur staging-batch-workbook))
                (let ((fresh (%new-batch-workbook idx)))
                  (##vector-set! %wb-slots idx fresh) (atomic-fxbox-fetch-add! %wb-misses-af 1 (memory-order relaxed)) fresh)))
            (scan (##fx+ step 1))))))))
(def (%release-batch-workbook! (wb : staging-batch-workbook)) => :void
  (let ((bufs (staging-batch-workbook-bufs wb)) (idx (staging-batch-workbook-pool-slot wb)))
    (let clr ((i 0)) (when (##fx< i 32) (##vector-set! bufs i #f) (clr (##fx+ i 1))))
    (when (and (##fx>= idx 0) (##fx< idx +batch-workbook-pool-cap+))
      (atomic-fxbox-set! (:- (##vector-ref %wb-busy idx) AtomicFxBox) 0 (memory-order release)))) (void))
(def (staging-batch-workbook-pool-stats) => :list
  (let ((pooled (let lp ((i 0) (c 0))
                  (if (##fx>= i +batch-workbook-pool-cap+) c
                    (lp (##fx+ i 1) (if (and (staging-batch-workbook? (##vector-ref %wb-slots i))
                                             (##fx= (atomic-fxbox-ref (:- (##vector-ref %wb-busy i) AtomicFxBox) (memory-order acquire)) 0))
                                      (##fx+ c 1) c))))))
    `((pooled . ,pooled) (hits . ,(atomic-fxbox-ref %wb-hits-af (memory-order acquire))) (misses . ,(atomic-fxbox-ref %wb-misses-af (memory-order acquire))))))

(def (%batch-tag-hash32 (tag : :string)) => :fixnum
  (let ((h (fnv64-string tag))) (if (fixnum? h) (fxand h #xFFFFFFFF) (:- (bitwise-and h #xFFFFFFFF) :fixnum))))

(def (%batch-stamp-slab-prefix! (buf : :u8vector) (base : :fixnum) (sid : :fixnum) (bidx : :fixnum) (th : :fixnum) (wlen : :fixnum)) => :void
  (u8-put-u32-le! buf base (fxand sid #xFFFFFFFF)) (u8-put-u32-le! buf (fx+ base 4) (fxand bidx #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 8) th) (u8-put-u32-le! buf (fx+ base 12) wlen) (void))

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

;; Cooperative multi-ticket CQE waiter: drains up to 32 CQEs per VSync harvest quantum.
(def (%batch-await-all-tickets!
       (bank : oneshot-io-ticket-bank) (harvest-fn : :procedure) (tkts : :s32vector)
       (posted-n : :fixnum) (cqes-out : :s32vector) (tkt-active : :u8vector)) => :fixnum
  (let ((remaining posted-n) (quanta 0))
    (let loop ((attempt 0))
      (if (##fx<= remaining 0) quanta
        (begin
          (oneshot-ticket-harvest-batch! bank harvest-fn +interconnect-max-harvest-budget+)
          (set! quanta (##fx+ quanta 1))
          (let scan ((i 0))
            (when (##fx< i posted-n)
              (when (##fx= (##u8vector-ref tkt-active i) 1)
                (let ((st (oneshot-ticket-consume-status! bank (s32vector-ref tkts i))))
                  (when (##fx>= st 0)
                    (s32vector-set! cqes-out i st) (##u8vector-set! tkt-active i 0)
                    (set! remaining (##fx- remaining 1)))))
              (scan (##fx+ i 1))))
          (cond ((##fx<= remaining 0) quanta)
                ((##fx>= attempt +batch-coop-max-yields+) quanta)
                (else (thread-yield!) (loop (##fx+ attempt 1)))))))))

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
                           (let ((k (fxmin cap (fx- n base))) (chunk-bytes 0))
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
                                 (if (##fx>= chunk-bytes 32768) (%batch-run-smp-slices! (##fx- k hashed) hash-slice!) (hash-slice! 0 (##fx- k hashed)))))
                             (let ((leased 0))
                               (with-cleanup-fast
                                 (let rel ((j 0))
                                   (when (##fx< j leased)
                                     (let ((off (s32vector-ref w.offs j)))
                                       (when (##fx>= off 0)
                                         (staging-arena-release-tx-offset! e.fast-geometry (s32vector-ref bcls-all (##fx+ base j)) off)
                                         (s32vector-set! w.offs j -1)))
                                     (when (##fx= (##u8vector-ref w.tkt-act j) 1)
                                       (oneshot-ticket-release! e.ticket-bank (s32vector-ref w.tkts j))
                                       (##u8vector-set! w.tkt-act j 0))
                                     (rel (##fx+ j 1))))
                                 (let retry-acq ((tries 0))
                                   (let acq ((j 0))
                                     (when (##fx< j k)
                                       (let* ((idx (##fx+ base j)) (bcls (s32vector-ref bcls-all idx))
                                              (off (staging-arena-acquire-tx-offset! e.fast-geometry bcls)))
                                         (when (##fx>= off 0)
                                           (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
                                             (if (##fx< tkt 0)
                                               (staging-arena-release-tx-offset! e.fast-geometry bcls off)
                                               (begin
                                                 (s32vector-set! w.offs j off) (s32vector-set! w.tkts j tkt)
                                                 (s32vector-set! w.flens j (staging-bucket-frame-bytes bcls))
                                                 (##u8vector-set! w.tkt-act j 1)
                                                 (set! leased (##fx+ j 1)) (acq (##fx+ j 1)))))))))
                                   (when (and (##fx= leased 0) (##fx< tries 64))
                                     (thread-yield!) (retry-acq (##fx+ tries 1))))
                                 (let ((posted 0))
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
                                     (let plp ((j 0))
                                       (when (##fx< j leased)
                                         (let* ((bcls  (s32vector-ref bcls-all (##fx+ base j)))
                                                (flags (if (##fx< j (##fx- leased 1))
                                                         (##fxior bcls +interconnect-post-defer-doorbell+) bcls))
                                                (rc    (interconnect-ep-post-doorbell!
                                                         e.fast-ep flags peer-slot (s32vector-ref w.offs j)
                                                         (s32vector-ref w.flens j) (s32vector-ref w.tkts j))))
                                           (if (##fx= rc +interconnect-status-ok+)
                                             (begin (set! posted (##fx+ posted 1)) (plp (##fx+ j 1)))
                                             (begin
                                               (oneshot-ticket-release! e.ticket-bank (s32vector-ref w.tkts j))
                                               (##u8vector-set! w.tkt-act j 0)
                                               (when (or (##fx= rc +interconnect-status-qp-cap-evict+)
                                                         (##fx= rc +interconnect-status-ring-full+))
                                                 (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))))))))
                                     (when (##fx> posted 0)
                                       (set! harv-q (##fx+ harv-q
                                         (%batch-await-all-tickets! e.ticket-bank e.fast-harvest-fn w.tkts posted w.cqes w.tkt-act)))
                                       (let rlp ((j 0))
                                         (when (##fx< j posted)
                                           (let* ((idx (##fx+ base j)) (cqe (s32vector-ref w.cqes j))
                                                  (bcls (s32vector-ref bcls-all idx)))
                                             (cond
                                               ((##fx= cqe +interconnect-status-ok+)
                                                (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                                                (##u8vector-set! w.done j 1)
                                                (when (and (s32vector? out-offs-opt) (s32vector? out-flens-opt))
                                                  (s32vector-set! (:- out-offs-opt :s32vector) (##fx+ out-base idx) (s32vector-ref w.offs j))
                                                  (s32vector-set! (:- out-flens-opt :s32vector) (##fx+ out-base idx) (s32vector-ref w.flens j)))
                                                (when collect-receipts?
                                                  (##vector-set! rcpts idx
                                                    (make-staging-tx-receipt 'ok-fast 'fast-ring bcls
                                                      (s32vector-ref w.offs j) (s32vector-ref w.flens j) (+ epoch-seq-base idx))))
                                                (set! fast-cnt (##fx+ fast-cnt 1)))
                                               ((##fx= cqe +interconnect-status-uc-dropped+)
                                                (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed)))
                                               (else
                                                (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                                (##u8vector-set! w.done j 2)
                                                (when collect-receipts?
                                                  (##vector-set! rcpts idx
                                                    (make-staging-tx-receipt 'fail-closed-integrity 'rejected bcls
                                                      (s32vector-ref w.offs j) (s32vector-ref w.flens j) (+ epoch-seq-base idx))))
                                                (set! rej-cnt (##fx+ rej-cnt 1))))
                                             (rlp (##fx+ j 1)))))))))
                               (let ((step (if (##fx> leased 0) leased k)))
                                 (let flp ((j 0))
                                   (when (##fx< j step)
                                     (when (##fx= (##u8vector-ref w.done j) 0)
                                       (let* ((idx (##fx+ base j))
                                              (r   (staging-transport-send-capsule!
                                                     ep kind peer-slot ucan-slot (+ epoch-seq-base idx)
                                                     (%batch-item-risk risk-spec idx)
                                                     (:- (##vector-ref payloads-vec idx) :u8vector)
                                                     (%batch-item-len lens-vec idx) 0 0
                                                     (%batch-item-off payload-offs-opt idx))))
                                         (when collect-receipts? (##vector-set! rcpts idx r))
                                         (cond
                                           ((eq? (staging-tx-receipt-route r) 'fast-ring) (set! fast-cnt (##fx+ fast-cnt 1)))
                                           ((eq? (staging-tx-receipt-route r) 'ip-escape) (set! esc-cnt (##fx+ esc-cnt 1)))
                                           (else (set! rej-cnt (##fx+ rej-cnt 1))))))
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
       (src-offs-opt : :t := #f) (src-len-opt : :fixnum := -1) (post-encode-verify-fn : :t := #f)) => staging-batch-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let ((n (if (fx>= count-opt 0) (fxmin count-opt (vector-length slabs-vec)) (vector-length slabs-vec))))
      (cond
        ((fx<= n 0) (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 '#()))
        ((> risk-mnats +staging-law3-risk-cap-mnats+)
         (atomic-fxbox-fetch-add! (staging-transport-endpoint-law3-reject-af t.staging-ep) 1 (memory-order relaxed))
         (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 (if collect-receipts? (make-vector n #f) '#())))
        (else
         (let ((wb (%acquire-batch-workbook!)))
           (atomic-fxbox-fetch-add! %batch-inflight-af 1 (memory-order relaxed))
           (with-cleanup-fast
             (begin (atomic-fxbox-fetch-add! %batch-inflight-af -1 (memory-order relaxed)) (%release-batch-workbook! wb))
             (using (w wb :- staging-batch-workbook)
               (let* ((slot     (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
                                  (:- peer-slot-override :fixnum) (staging-wire-transport-peer-slot tr peer-did)))
                      (thash    (%batch-tag-hash32 tag))
                      (eseq0    (atomic-fxbox-fetch-add! t.epoch-seq-af n (memory-order acquire-release)))
                      (cap      (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
                      (quant?   (and (memq stratum '(active calm ultra-calm)) #t))
                      (has-so?  (and (s32vector? src-offs-opt) (fx>= src-len-opt 0)))
                      (all-r    (if collect-receipts? (make-vector n #f) '#()))
                      (fast-tot 0) (esc-tot 0) (db-tot 0) (wr-tot 0) (hq-tot 0)
                      (raw-tot  0) (wire-tot 0) (last-st 'ok-chained-fast))
                 (let chunk-lp ((base 0))
                   (when (and (##fx< base n) (not (eq? last-st 'fail-closed-seqlock-retry)))
                     (let ((k (fxmin cap (fx- n base))))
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
                                    (elen (staging-kv-encoded-size stratum rlen))
                                    (need (##fx+ +staging-envelope-bytes+ (##fx+ +staging-raw-slab-prefix-bytes+ elen))))
                               (set! raw-tot (##fx+ raw-tot rlen)) (##u8vector-set! w.pld j 0)
                               (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool need)))
                                 (##vector-set! w.bufs j buf)
                                 (when pooled? (##u8vector-set! w.pld j 1)) (s32vector-set! w.lens j -1)))
                             (alp (##fx+ j 1))))
                         (let ((enc-slice!
                                 (lambda (s e-idx)
                                   (let elp ((j s))
                                     (when (##fx< j e-idx)
                                       (let* ((idx  (##fx+ base j))
                                              (slab (:- (##vector-ref slabs-vec idx) :u8vector))
                                              (soff (if has-so? (s32vector-ref (:- src-offs-opt :s32vector) idx) 0))
                                              (rlen (if has-so? src-len-opt (##u8vector-length slab)))
                                              (buf  (:- (##vector-ref w.bufs j) :u8vector))
                                              (written (staging-kv-encode-into!
                                                         stratum slab soff rlen buf
                                                         (##fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+))))
                                         (when (##fx>= written 0)
                                           (%batch-stamp-slab-prefix! buf +staging-envelope-bytes+ stream-id (##fx+ block-idx-base idx) thash written)
                                           (s32vector-set! w.lens j (##fx+ +staging-raw-slab-prefix-bytes+ written))))
                                       (elp (##fx+ j 1)))))))
                           (if quant? (%batch-run-smp-slices! k enc-slice!) (enc-slice! 0 k)))
                         ;; Fail-Closed pre-post Seqlock fence: abort BEFORE touching ring if source mutated mid-encode!
                         (if (and (procedure? post-encode-verify-fn) (not (post-encode-verify-fn)))
                           (set! last-st 'fail-closed-seqlock-retry)
                           (begin
                             (let vlp ((j 0))
                               (when (##fx< j k)
                                 (let ((tlen (s32vector-ref w.lens j)))
                                   (when (##fx< tlen +staging-raw-slab-prefix-bytes+)
                                     (error "staging-wire-transport-send-encoded-kv-batch!: encode failed" stratum j))
                                   (set! wire-tot (##fx+ wire-tot (##fx- tlen +staging-raw-slab-prefix-bytes+))))
                                 (vlp (##fx+ j 1))))
                             (let ((br (staging-transport-send-capsule-batch!
                                         t.staging-ep +staging-kind-pd-capsule+ slot 1 (+ eseq0 base)
                                         risk-mnats w.bufs w.lens w.poffs k k collect-receipts? out-offs-opt out-flens-opt base)))
                               (set! fast-tot (##fx+ fast-tot (staging-batch-tx-receipt-fast-blocks br))) (set! esc-tot (##fx+ esc-tot (staging-batch-tx-receipt-ip-escaped-blocks br)))
                               (set! db-tot (##fx+ db-tot (staging-batch-tx-receipt-doorbells-rung br))) (set! wr-tot (##fx+ wr-tot (staging-batch-tx-receipt-wrs-posted br)))
                               (set! hq-tot (##fx+ hq-tot (staging-batch-tx-receipt-harvest-quanta br))) (set! last-st (staging-batch-tx-receipt-status br))
                               (when collect-receipts?
                                 (let ((sub (staging-batch-tx-receipt-receipts br)))
                                   (let clp ((j 0)) (when (##fx< j k) (##vector-set! all-r (##fx+ base j) (##vector-ref sub j)) (clp (##fx+ j 1))))))))))
                       (chunk-lp (##fx+ base k)))))
                 (let ((ok-blocks (fx+ fast-tot esc-tot)))
                   (when (fx> ok-blocks 0)
                     (atomic-fxbox-fetch-add! t.raw-slabs-sent-af ok-blocks (memory-order relaxed))
                     (when (and collect-receipts? (fx> (vector-length all-r) 0))
                       (let ((last-r (vector-ref all-r (fx- n 1))))
                         (when last-r (atomic-box-set! t.last-receipt-ab last-r (memory-order release))))))
                   (make-staging-batch-tx-receipt
                     (cond
                       ((eq? last-st 'fail-closed-seqlock-retry) 'fail-closed-seqlock-retry)
                       ((eq? last-st 'fail-closed-integrity) 'fail-closed-integrity)
                       ((and (fx= fast-tot n) (fx= esc-tot 0)) 'ok-chained-fast)
                       ((fx= fast-tot 0) 'ok-ip-escape)
                       (else 'ok-mixed-escape))
                     n fast-tot esc-tot db-tot wr-tot hq-tot raw-tot wire-tot
                     (fxmax 0 (fx- raw-tot wire-tot)) all-r)))))))))))

;; Shannon x Roofline guided multi-block P/D KV handoff (`'coalesce-batch -> 32:1` vs `'direct-post -> 1:1`).
(def (pd-staging-dispatch-kv-batch-handoff!
       (coord : :t) (peer-did : :string) (actor-name : :string) (block-idx-base : :fixnum)
       (slabs-vec : :vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer := 1000000) (latency-us : :flonum := 10.0) (achieved-gb-s : :flonum := 4.0)
       (peer-slot-override : :t := #f) (congestion-level : :fixnum := 0)
       (max-batch-wrs : :fixnum := +staging-batch-max-wrs+) (collect-receipts? : :boolean := #f)
       (out-offs-opt : :t := #f) (out-flens-opt : :t := #f) (count-opt : :fixnum := -1)
       (src-offs-opt : :t := #f) (src-len-opt : :fixnum := -1) (post-encode-verify-fn : :t := #f)) => staging-batch-tx-receipt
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
                           collect-receipts? out-offs-opt out-flens-opt n src-offs-opt src-len-opt post-encode-verify-fn))
                  (ok-n  (fx+ (staging-batch-tx-receipt-fast-blocks br) (staging-batch-tx-receipt-ip-escaped-blocks br)))
                  (saved (staging-batch-tx-receipt-shannon-bytes-saved br)))
             (when (fx> ok-n 0) (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-handoffs-ok-af coord) ok-n (memory-order relaxed)))
             (when (fx> saved 0) (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-bytes-saved-af coord) saved (memory-order relaxed)))
             br)))))))
