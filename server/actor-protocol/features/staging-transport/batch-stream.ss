;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 32:1 Chained-WR Batched Streaming P/D Handoff over `(actor-protocol +staging-transport)`.
;;;
;;; Wires Roofline-driven coalescing (`StagingShannonRooflinePolicy.`) directly into the
;;; C11 blind actuator's `KONT_IC_POST_DEFER_DOORBELL` 32:1 chained-WR ring and 1-FFI
;;; contiguous `[64B KWAV | 16B slab prefix | StagingKvCodec.]` framing:
;;;   - Pre-validates Law-3 (`risk <= 105 mnats`) and bucket bounds across the ENTIRE batch
;;;     BEFORE touching any arena slot, ticket, or MMIO doorbell (0 phantom MMIO).
;;;   - Posts `k - 1` deferred WRs + `1` commit WR (`k <= 32`) -> strictly `1` PCIe MMIO
;;;     doorbell per chunk (`doorbell_ratio = k:1`), harvested in `1` VSync harvest quantum.
;;;   - Linearizable exact-once slot & ticket release under `with-cleanup-fast`, plus
;;;     automatic zero-error IP-escape fallback on Apple TB5 10-QP overflow (`peer-slot >= 10`)
;;;     or UC silent frame drop (`KONT_IC_ERR_UC_DROPPED`).
;;;   - Strictly ZERO C/FFI imports, ZERO OS mutexes, ZERO `thread-sleep!`, `< 380` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-string)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
                 staging-kv-encoded-size staging-kv-encode-into!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
                 slab-pool-acquire! slab-pool-release!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-harvest-budget+
                 +interconnect-post-defer-doorbell+
                 +interconnect-status-ok+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-qp-cap-evict+
                 +interconnect-status-ring-full+
                 interconnect-ep-post-doorbell!
                 interconnect-ep-read-doorbell-stats)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+
                 +staging-kind-pd-capsule+
                 +staging-law3-risk-cap-mnats+
                 staging-select-bucket-class
                 staging-bucket-frame-bytes
                 staging-compute-payload-fnv64
                 staging-arena-acquire-tx-offset!
                 staging-arena-release-tx-offset!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-io-ticket-bank
                 oneshot-ticket-slot
                 oneshot-ticket-acquire!
                 oneshot-ticket-consume-status!
                 oneshot-ticket-release!
                 oneshot-ticket-harvest-batch!)
        "./objects.ss"
        "./shannon-roofline-policy.ss"
        "./ensemble-wire-adapter.ss"
        "./pd-staging-handoff.ss")

(export
  +staging-batch-max-wrs+
  (struct-out staging-batch-tx-receipt)
  staging-transport-send-capsule-batch!
  staging-wire-transport-send-encoded-kv-batch!
  pd-staging-dispatch-kv-batch-handoff!)

(def +staging-batch-max-wrs+ 32)
(def +batch-coop-max-yields+ 65536)

(defstruct staging-batch-tx-receipt
  ((status              : :symbol)   ; 'ok-chained-fast | 'ok-mixed-escape | 'ok-ip-escape | 'fail-closed-*
   (blocks-total        : :fixnum)
   (fast-blocks         : :fixnum)
   (ip-escaped-blocks   : :fixnum)
   (doorbells-rung      : :fixnum)
   (wrs-posted          : :fixnum)
   (harvest-quanta      : :fixnum)
   (raw-bytes-total     : :fixnum)
   (wire-bytes-total    : :fixnum)
   (shannon-bytes-saved : :fixnum)
   (receipts            : :vector))
  id: tao3k/kontinuum#staging-batch-tx-receipt
  final: #t)

(def (%batch-tag-hash32 (tag : :string)) => :fixnum
  (let ((h (fnv64-string tag)))
    (if (fixnum? h) (fxand h #xFFFFFFFF) (:- (bitwise-and h #xFFFFFFFF) :fixnum))))

(def (%batch-stamp-slab-prefix!
       (buf : :u8vector) (base : :fixnum) (stream-id : :fixnum)
       (block-idx : :fixnum) (thash : :fixnum) (wire-len : :fixnum)) => :void
  (u8-put-u32-le! buf base (fxand stream-id #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 4) (fxand block-idx #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 8) thash)
  (u8-put-u32-le! buf (fx+ base 12) wire-len)
  (void))

(def (%batch-item-risk risk-spec (i : :fixnum)) => :integer
  (if (vector? risk-spec) (:- (vector-ref risk-spec i) :integer) (:- risk-spec :integer)))

(def (%batch-item-off offs-opt (i : :fixnum)) => :fixnum
  (if (vector? offs-opt) (:- (vector-ref offs-opt i) :fixnum) 0))

(def (%batch-item-len lens-vec (i : :fixnum)) => :fixnum
  (if (s32vector? lens-vec)
    (s32vector-ref lens-vec i)
    (:- (vector-ref lens-vec i) :fixnum)))

;; Pre-validate ALL items before acquiring any slot, ticket, or MMIO doorbell (0 phantom MMIO).
(def (%batch-prevalidate
       (n : :fixnum) (payloads-vec : :vector) lens-vec offs-opt risk-spec
       (bcls-out : :s32vector)) => :symbol
  (let lp ((i 0))
    (if (fx>= i n)
      'ok
      (let* ((buf  (:- (vector-ref payloads-vec i) :u8vector))
             (plen (%batch-item-len lens-vec i))
             (poff (%batch-item-off offs-opt i))
             (bcls (staging-select-bucket-class plen))
             (risk (%batch-item-risk risk-spec i)))
        (cond
          ((or (fx< bcls 0) (fx< poff 0) (fx> (fx+ poff plen) (u8vector-length buf)))
           'fail-closed-oversize)
          ((> risk +staging-law3-risk-cap-mnats+)
           'fail-closed-law3)
          (else
           (s32vector-set! bcls-out i bcls)
           (lp (fx+ i 1))))))))

;; Cooperative multi-ticket CQE waiter: drains up to 32 CQEs per VSync harvest quantum
;; until all `posted-n` fast tickets in the current chunk have completed.
(def (%batch-await-all-tickets!
       (bank : oneshot-io-ticket-bank) (harvest-fn : :procedure)
       (tkts : :s32vector) (posted-n : :fixnum)
       (cqes-out : :s32vector) (tkt-active : :u8vector)) => :fixnum
  (let ((remaining posted-n)
        (quanta 0))
    (let loop ((attempt 0))
      (if (fx<= remaining 0)
        quanta
        (begin
          (oneshot-ticket-harvest-batch! bank harvest-fn +interconnect-max-harvest-budget+)
          (set! quanta (fx+ quanta 1))
          (let scan ((i 0))
            (when (fx< i posted-n)
              (when (fx= (u8vector-ref tkt-active i) 1)
                (let ((st (oneshot-ticket-consume-status! bank (s32vector-ref tkts i))))
                  (when (fx>= st 0)
                    (s32vector-set! cqes-out i st)
                    (u8vector-set! tkt-active i 0)
                    (set! remaining (fx- remaining 1)))))
              (scan (fx+ i 1))))
          (cond
            ((fx<= remaining 0) quanta)
            ((fx>= attempt +batch-coop-max-yields+) quanta)
            (else (thread-yield!) (loop (fx+ attempt 1)))))))))

;; Lock-free 32:1 chained-WR capsule batch transmitter.
;; Posts `chunk - 1` deferred WRs (`KONT_IC_POST_DEFER_DOORBELL`) + `1` commit WR
;; (`doorbell_ratio = chunk:1`), harvests all CQEs in 1 quantum, releases all leased
;; arena slots exact-once, and transparently IP-escapes 10-QP overflows or UC drops.
(def (staging-transport-send-capsule-batch!
       (ep : staging-transport-endpoint)
       (kind : :fixnum) (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq-base : :integer) (risk-spec : :t)
       (payloads-vec : :vector) (lens-vec : :t)
       (payload-offs-opt : :t := #f)
       (chunk-cap : :fixnum := +staging-batch-max-wrs+)) => staging-batch-tx-receipt
  (using (e ep :- staging-transport-endpoint)
    (let* ((n (vector-length payloads-vec))
           (cap (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
           (rcpts (make-vector n #f)))
      (if (fx<= n 0)
        (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 rcpts)
        (let* ((bcls-all (make-s32vector n -1))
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
               (let* ((fast-cnt 0)
                     (esc-cnt  0)
                     (rej-cnt  0)
                     (harv-q   0)
                     (wire-tot 0)
                     (offs     (make-s32vector cap -1))
                     (tkts     (make-s32vector cap -1))
                     (flens    (make-s32vector cap 0))
                     (cqes     (make-s32vector cap -1))
                     (tkt-act  (make-u8vector  cap 0))
                     (fnvs     (make-vector    cap 0))
                     (fallback (lambda ((idx : :fixnum))
                                 (let* ((buf  (:- (vector-ref payloads-vec idx) :u8vector))
                                        (plen (%batch-item-len lens-vec idx))
                                        (poff (%batch-item-off payload-offs-opt idx))
                                        (risk (%batch-item-risk risk-spec idx))
                                        (r    (staging-transport-send-capsule!
                                                ep kind peer-slot ucan-slot (+ epoch-seq-base idx)
                                                risk buf plen 0 0 poff)))
                                   (vector-set! rcpts idx r)
                                   (cond
                                     ((eq? (staging-tx-receipt-route r) 'fast-ring)
                                      (set! fast-cnt (fx+ fast-cnt 1)))
                                     ((eq? (staging-tx-receipt-route r) 'ip-escape)
                                      (set! esc-cnt (fx+ esc-cnt 1)))
                                     (else
                                      (set! rej-cnt (fx+ rej-cnt 1))))))))
                 (let chunk-lp ((base 0))
                   (when (fx< base n)
                     (let ((k (fxmin cap (fx- n base))))
                       ;; 1. Pre-compute FNV-1a-64 digests outside arena leases.
                       (let hlp ((j 0))
                         (when (fx< j k)
                           (let* ((idx  (fx+ base j))
                                  (plen (%batch-item-len lens-vec idx))
                                  (poff (%batch-item-off payload-offs-opt idx)))
                             (set! wire-tot (fx+ wire-tot plen))
                             (vector-set! fnvs j
                               (staging-compute-payload-fnv64
                                 (:- (vector-ref payloads-vec idx) :u8vector) poff plen))
                             (s32vector-set! offs j -1)
                             (s32vector-set! tkts j -1)
                             (s32vector-set! cqes j -1)
                             (u8vector-set! tkt-act j 0)
                             (hlp (fx+ j 1)))))
                       ;; 2. Acquire up to `k` fast arena slots + One-Shot I/O tickets.
                       (let ((leased 0))
                         (with-cleanup-fast
                           (let rel ((j 0))
                             (when (fx< j leased)
                               (let ((off (s32vector-ref offs j)))
                                 (when (fx>= off 0)
                                   (staging-arena-release-tx-offset!
                                     e.fast-geometry (s32vector-ref bcls-all (fx+ base j)) off)
                                   (s32vector-set! offs j -1)))
                               (when (fx= (u8vector-ref tkt-act j) 1)
                                 (oneshot-ticket-release! e.ticket-bank (s32vector-ref tkts j))
                                 (u8vector-set! tkt-act j 0))
                               (rel (fx+ j 1))))
                           (let acq ((j 0))
                             (when (fx< j k)
                               (let* ((idx  (fx+ base j))
                                      (bcls (s32vector-ref bcls-all idx))
                                      (off  (staging-arena-acquire-tx-offset! e.fast-geometry bcls)))
                                 (when (fx>= off 0)
                                   (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
                                     (if (fx< tkt 0)
                                       (staging-arena-release-tx-offset! e.fast-geometry bcls off)
                                       (begin
                                         (s32vector-set! offs j off)
                                         (s32vector-set! tkts j tkt)
                                         (s32vector-set! flens j (staging-bucket-frame-bytes bcls))
                                         (u8vector-set! tkt-act j 1)
                                         (set! leased (fx+ j 1))
                                         (acq (fx+ j 1)))))))))
                           ;; 3. Stage frames & post `leased - 1` deferred WRs + `1` commit WR.
                           (let ((posted 0))
                             (when (fx> leased 0)
                               (let wlp ((j 0))
                                 (when (fx< j leased)
                                   (let* ((idx  (fx+ base j))
                                          (bcls (s32vector-ref bcls-all idx))
                                          (plen (%batch-item-len lens-vec idx))
                                          (poff (%batch-item-off payload-offs-opt idx))
                                          (tkt  (s32vector-ref tkts j))
                                          (hbas (fxarithmetic-shift-left (oneshot-ticket-slot tkt) 6)))
                                     (staging-write-capsule-into-endpoint!
                                       e.fast-ep e.hdr-scratch-bank hbas (s32vector-ref offs j)
                                       bcls kind peer-slot ucan-slot (+ epoch-seq-base idx)
                                       (%batch-item-risk risk-spec idx)
                                       (:- (vector-ref payloads-vec idx) :u8vector) plen
                                       (vector-ref fnvs j) 0 0 0 poff)
                                     (wlp (fx+ j 1)))))
                               (let plp ((j 0))
                                 (when (fx< j leased)
                                   (let* ((idx   (fx+ base j))
                                          (bcls  (s32vector-ref bcls-all idx))
                                          (flags (if (fx< j (fx- leased 1))
                                                   (fxior bcls +interconnect-post-defer-doorbell+)
                                                   bcls))
                                          (rc    (interconnect-ep-post-doorbell!
                                                   e.fast-ep flags peer-slot
                                                   (s32vector-ref offs j) (s32vector-ref flens j)
                                                   (s32vector-ref tkts j))))
                                     (if (fx= rc +interconnect-status-ok+)
                                       (begin
                                         (set! posted (fx+ posted 1))
                                         (plp (fx+ j 1)))
                                       (begin
                                         (oneshot-ticket-release! e.ticket-bank (s32vector-ref tkts j))
                                         (u8vector-set! tkt-act j 0)
                                         (when (or (fx= rc +interconnect-status-qp-cap-evict+)
                                                   (fx= rc +interconnect-status-ring-full+))
                                           (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))))))))
                               ;; 4. Harvest all `posted` CQEs in 1 single VSync quantum.
                               (when (fx> posted 0)
                                 (set! harv-q
                                   (fx+ harv-q
                                        (%batch-await-all-tickets!
                                          e.ticket-bank e.fast-harvest-fn tkts posted cqes tkt-act)))
                                 (let rlp ((j 0))
                                   (when (fx< j posted)
                                     (let* ((idx  (fx+ base j))
                                            (cqe  (s32vector-ref cqes j))
                                            (bcls (s32vector-ref bcls-all idx)))
                                       (cond
                                         ((fx= cqe +interconnect-status-ok+)
                                          (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                                          (vector-set! rcpts idx
                                            (make-staging-tx-receipt
                                              'ok-fast 'fast-ring bcls
                                              (s32vector-ref offs j) (s32vector-ref flens j)
                                              (+ epoch-seq-base idx)))
                                          (set! fast-cnt (fx+ fast-cnt 1)))
                                         ((fx= cqe +interconnect-status-uc-dropped+)
                                          (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed)))
                                         (else
                                          (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                          (vector-set! rcpts idx
                                            (make-staging-tx-receipt
                                              'fail-closed-integrity 'rejected bcls
                                              (s32vector-ref offs j) (s32vector-ref flens j)
                                              (+ epoch-seq-base idx)))
                                          (set! rej-cnt (fx+ rej-cnt 1))))
                                       (rlp (fx+ j 1)))))))))
                       ;; 5. Outside fast-slot lease: seamlessly IP-escape any QP-evicted or UC-dropped item.
                       (let flp ((j 0))
                         (when (fx< j k)
                           (let ((idx (fx+ base j)))
                             (unless (vector-ref rcpts idx)
                               (fallback idx)))
                           (flp (fx+ j 1))))
                       (chunk-lp (fx+ base k)))))
                 (let-values (((db1 wr1 _cf1) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                   (let ((st (cond
                               ((fx> rej-cnt 0) 'fail-closed-integrity)
                               ((and (fx= fast-cnt n) (fx= esc-cnt 0)) 'ok-chained-fast)
                               ((fx= fast-cnt 0) 'ok-ip-escape)
                               (else 'ok-mixed-escape))))
                     (make-staging-batch-tx-receipt
                       st n fast-cnt esc-cnt
                       (fxmax 0 (fx- db1 db0)) (fxmax 0 (fx- wr1 wr0))
                       harv-q wire-tot wire-tot 0 rcpts)))))))))))))

;; Encode `1..N` EMUU-KV slabs directly into pooled 1-FFI contiguous scratch buffers
;; `[64B KWAV headroom | 16B raw-slab prefix | StagingKvCodec.]` and stream them via
;; 32:1 chained-WR doorbells (`1` PCIe MMIO doorbell per 32 KV blocks!).
(def (staging-wire-transport-send-encoded-kv-batch!
       (tr : staging-ensemble-wire-transport)
       (peer-did : :string) (actor-name : :string) (tag : :string)
       (stream-id : :fixnum) (block-idx-base : :fixnum)
       (stratum : :symbol) (slabs-vec : :vector)
       (risk-mnats : :integer := 0)
       (peer-slot-override : :t := #f)
       (chunk-cap : :fixnum := +staging-batch-max-wrs+)) => staging-batch-tx-receipt
  (using (t tr :- staging-ensemble-wire-transport)
    (let ((n (vector-length slabs-vec)))
      (cond
        ((fx<= n 0)
         (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 (make-vector 0 #f)))
        ((> risk-mnats +staging-law3-risk-cap-mnats+)
         (atomic-fxbox-fetch-add!
           (staging-transport-endpoint-law3-reject-af t.staging-ep) 1 (memory-order relaxed))
         (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 (make-vector n #f)))
        (else
         (let* ((slot     (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
                            (:- peer-slot-override :fixnum)
                            (staging-wire-transport-peer-slot tr peer-did)))
                (thash    (%batch-tag-hash32 tag))
                (eseq0    (atomic-fxbox-fetch-add! t.epoch-seq-af n (memory-order acquire-release)))
                (cap      (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
                (all-r    (make-vector n #f))
                (fast-tot 0) (esc-tot 0) (db-tot 0) (wr-tot 0) (hq-tot 0)
                (raw-tot  0) (wire-tot 0) (last-st 'ok-chained-fast))
           (let chunk-lp ((base 0))
             (when (fx< base n)
               (let* ((k     (fxmin cap (fx- n base)))
                      (bufs  (make-vector k #f))
                      (pld   (make-u8vector k 0))
                      (lens  (make-s32vector k 0))
                      (offs  (make-vector k +staging-envelope-bytes+)))
                 (with-cleanup-fast
                   (let rel ((j 0))
                     (when (fx< j k)
                       (when (and (fx= (u8vector-ref pld j) 1) (u8vector? (vector-ref bufs j)))
                         (slab-pool-release! t.tx-scratch-pool (:- (vector-ref bufs j) :u8vector))
                         (u8vector-set! pld j 0))
                       (rel (fx+ j 1))))
                   (let elp ((j 0))
                     (when (fx< j k)
                       (let* ((slab (:- (vector-ref slabs-vec (fx+ base j)) :u8vector))
                              (rlen (u8vector-length slab))
                              (elen (staging-kv-encoded-size stratum rlen))
                              (tlen (fx+ +staging-raw-slab-prefix-bytes+ elen))
                              (need (fx+ +staging-envelope-bytes+ tlen)))
                         (set! raw-tot (fx+ raw-tot rlen))
                         (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool need)))
                           (vector-set! bufs j buf)
                           (when pooled? (u8vector-set! pld j 1))
                           (let ((written (staging-kv-encode-into!
                                            stratum slab 0 rlen buf
                                            (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+))))
                             (when (fx< written 0)
                               (error "staging-wire-transport-send-encoded-kv-batch!: encode failed"
                                      stratum rlen))
                             (%batch-stamp-slab-prefix!
                               buf +staging-envelope-bytes+ stream-id (fx+ block-idx-base base j)
                               thash written)
                             (s32vector-set! lens j (fx+ +staging-raw-slab-prefix-bytes+ written))
                             (set! wire-tot (fx+ wire-tot written))))
                         (elp (fx+ j 1)))))
                   (let ((br (staging-transport-send-capsule-batch!
                               t.staging-ep +staging-kind-pd-capsule+ slot 1 (+ eseq0 base)
                               risk-mnats bufs lens offs k)))
                     (set! fast-tot (fx+ fast-tot (staging-batch-tx-receipt-fast-blocks br)))
                     (set! esc-tot  (fx+ esc-tot  (staging-batch-tx-receipt-ip-escaped-blocks br)))
                     (set! db-tot   (fx+ db-tot   (staging-batch-tx-receipt-doorbells-rung br)))
                     (set! wr-tot   (fx+ wr-tot   (staging-batch-tx-receipt-wrs-posted br)))
                     (set! hq-tot   (fx+ hq-tot   (staging-batch-tx-receipt-harvest-quanta br)))
                     (set! last-st  (staging-batch-tx-receipt-status br))
                     (let ((sub (staging-batch-tx-receipt-receipts br)))
                       (let clp ((j 0))
                         (when (fx< j k)
                           (vector-set! all-r (fx+ base j) (vector-ref sub j))
                           (clp (fx+ j 1)))))))
                 (chunk-lp (fx+ base k)))))
           (let ((ok-blocks (fx+ fast-tot esc-tot)))
             (when (fx> ok-blocks 0)
               (atomic-fxbox-fetch-add! t.raw-slabs-sent-af ok-blocks (memory-order relaxed))
               (let ((last-r (vector-ref all-r (fx- n 1))))
                 (when last-r
                   (atomic-box-set! t.last-receipt-ab last-r (memory-order release)))))
             (make-staging-batch-tx-receipt
               (cond
                 ((eq? last-st 'fail-closed-integrity) 'fail-closed-integrity)
                 ((and (fx= fast-tot n) (fx= esc-tot 0)) 'ok-chained-fast)
                 ((fx= fast-tot 0) 'ok-ip-escape)
                 (else 'ok-mixed-escape))
               n fast-tot esc-tot db-tot wr-tot hq-tot raw-tot wire-tot
               (fxmax 0 (fx- raw-tot wire-tot)) all-r))))))))

;; Shannon x Roofline guided multi-block P/D KV handoff fusing rate-distortion stratum
;; selection, Roofline coalescing (`'coalesce-batch -> 32:1` vs `'direct-post -> 1:1`),
;; Law-3 pre-gating (`0` phantom doorbells), and coordinator telemetry updates.
(def (pd-staging-dispatch-kv-batch-handoff!
       (coord : :t) (peer-did : :string) (actor-name : :string)
       (block-idx-base : :fixnum) (slabs-vec : :vector)
       (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer := 1000000) (latency-us : :flonum := 10.0) (achieved-gb-s : :flonum := 4.0)
       (peer-slot-override : :t := #f) (congestion-level : :fixnum := 0)
       (max-batch-wrs : :fixnum := +staging-batch-max-wrs+)) => staging-batch-tx-receipt
  (unless (pd-staging-handoff-coordinator? coord)
    (error "pd-staging-dispatch-kv-batch-handoff!: expected pd-staging-handoff-coordinator" coord))
  (let ((n (vector-length slabs-vec)))
    (if (fx<= n 0)
      (make-staging-batch-tx-receipt 'fail-closed-empty 0 0 0 0 0 0 0 0 0 (make-vector 0 #f))
      (let* ((tr      (pd-staging-handoff-coordinator-transport coord))
             (pol     (staging-ensemble-wire-transport-policy tr))
             (sample  (u8vector-length (:- (vector-ref slabs-vec 0) :u8vector)))
             (plan    (staging-shannon-select-plan
                        pol raw-floor-q16 fresh? live-h-mbits margin-milli sample risk-mnats
                        congestion-level: congestion-level))
             (eff-len (staging-framing-plan-effective-payload-bytes plan))
             (roof    (staging-roofline-evaluate pol flops (fx* eff-len n) latency-us achieved-gb-s)))
        (cond
          ((fx< (staging-framing-plan-bucket-class plan) 0)
           (make-staging-batch-tx-receipt 'fail-closed-oversize n 0 0 0 0 0 0 0 0 (make-vector n #f)))
          ((not (staging-framing-plan-admitted-by-law3? plan))
           (atomic-fxbox-fetch-add!
             (pd-staging-handoff-coordinator-law3-rejects-af coord) 1 (memory-order acquire-release))
           (make-staging-batch-tx-receipt 'fail-closed-law3 n 0 0 0 0 0 0 0 0 (make-vector n #f)))
          (else
           (let* ((stratum (staging-framing-plan-stratum plan))
                  (sid     (atomic-fxbox-fetch-add!
                             (pd-staging-handoff-coordinator-stream-id-af coord) 1 (memory-order acquire-release)))
                  (chunk   (if (eq? (staging-roofline-decision-dispatch-mode roof) 'coalesce-batch)
                             (fxmax 1 (fxmin +staging-batch-max-wrs+ max-batch-wrs))
                             1))
                  (br      (staging-wire-transport-send-encoded-kv-batch!
                             tr peer-did actor-name "pd-delta-kv-batch" sid block-idx-base
                             stratum slabs-vec risk-mnats peer-slot-override chunk)))
             (let ((ok-n  (fx+ (staging-batch-tx-receipt-fast-blocks br)
                               (staging-batch-tx-receipt-ip-escaped-blocks br)))
                   (saved (staging-batch-tx-receipt-shannon-bytes-saved br)))
               (when (fx> ok-n 0)
                 (atomic-fxbox-fetch-add!
                   (pd-staging-handoff-coordinator-handoffs-ok-af coord) ok-n (memory-order acquire-release)))
               (when (fx> saved 0)
                 (atomic-fxbox-fetch-add!
                   (pd-staging-handoff-coordinator-bytes-saved-af coord) saved (memory-order acquire-release)))
               br))))))))
