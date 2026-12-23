;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Zero-Copy Direct-Into-Staging-Ring TX Encoder & Workbook Pool
;;; (`server/actor-protocol/features/staging-transport/batch-direct-tx.ss`).
;;;
;;; Eliminates the intermediate `t.tx-scratch-pool` acquire/encode/copy/release on `sbuf`-backed
;;; staging rings by encoding directly from Prefill Arena `backing-u8` into leased ring slots
;;; `sbuf[arena-off + 80 ..]`, enforcing the Fail-Closed pre-post Seqlock fence BEFORE any FNV/KWAV
;;; commit or doorbell, computing zero-bignum FNV-64 limbs directly on L1-hot `sbuf`, ringing ONE
;;; 32:1 chained-WR doorbell, and executing zero-copy UC-drop/10-QP IP-escape directly from the
;;; still-leased `sbuf` slice BEFORE releasing the TX slot.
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
                 interconnect-ep-post-doorbell! interconnect-ep-read-doorbell-stats)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-b2-base+ +staging-b3-base+
                 +staging-envelope-bytes+ +staging-kind-pd-capsule+ +staging-law3-risk-cap-mnats+
                 staging-arena-geometry staging-arena-geometry-b0-inuse-masks staging-arena-geometry-b1-inuse-masks
                 staging-select-bucket-class staging-bucket-frame-bytes staging-bucket-max-payload
                 staging-compute-payload-fnv64-limbs staging-pack-capsule-header-limbs!
                 staging-arena-acquire-tx-offset! staging-arena-release-tx-offset!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-io-ticket-bank oneshot-ticket-acquire!
                 oneshot-ticket-consume-status! oneshot-ticket-release! oneshot-ticket-harvest-batch!)
        "./objects.ss" "./ensemble-wire-adapter.ss")

(export +staging-batch-max-wrs+ +batch-coop-max-yields+ +batch-smp-min-bytes+ +batch-smp-quant-min-bytes+ +batch-b0-frame-bytes+
        (struct-out staging-batch-tx-receipt)
        (struct-out staging-batch-workbook)
        %batch-inflight-af %batch-run-smp-slices! %batch-effective-chunk-cap %u32-limbs->u64
        %acquire-batch-workbook! %release-batch-workbook! %wb-b0-buf!
        staging-batch-workbook-pool-stats
        %batch-tag-hash32 %batch-stamp-slab-prefix! %batch-await-all-tickets!
        %batch-send-encoded-kv-direct-sbuf!)

(def (%batch-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))

(def +staging-batch-max-wrs+ 32)
(def +batch-coop-max-yields+ 65536)
;; Geometry-derived native -O2 SMP fan-out floors (avoid 3-thread spawn overhead on small <=32 KiB bursts).
(def +batch-smp-quant-min-bytes+ (staging-bucket-frame-bytes 1))
(def +batch-smp-min-bytes+       (fx* 2 (staging-bucket-frame-bytes 1)))
(def +batch-workbook-pool-cap+ (%batch-pow2-cap (fx* 2 (##current-vm-processor-count)) 8 128))
(def +batch-workbook-pool-mask+ (fx- +batch-workbook-pool-cap+ 1))

;; Derive bucket TX slot count strictly from live `staging-arena-geometry` & 32 MiB partition geometry.
(def (%batch-bucket-tx-slots (geom : staging-arena-geometry) (bcls : :fixnum)) => :fixnum
  (cond
    ((##fx= bcls 0) (##fxarithmetic-shift-left (##vector-length (staging-arena-geometry-b0-inuse-masks geom)) 5))
    ((##fx= bcls 1) (##fxarithmetic-shift-left (##vector-length (staging-arena-geometry-b1-inuse-masks geom)) 5))
    ((##fx= bcls 2) (fxmax 1 (fxquotient (fx- +staging-b3-base+ +staging-b2-base+) (fx* 2 (staging-bucket-frame-bytes 2)))))
    (else 1)))

;; Inflight-bounded fair-share chunk cap: prevents 12-core TX slot starvation (`12T x 16 > 128`) without hardcoding.
(def (%batch-effective-chunk-cap (geom : staging-arena-geometry) (bcls : :fixnum) (req-cap : :fixnum)) => :fixnum
  (let* ((inf  (fxmax 1 (atomic-fxbox-ref %batch-inflight-af (memory-order acquire))))
         (fair (fxmax 1 (fxquotient (%batch-bucket-tx-slots geom bcls) inf))))
    (fxmin req-cap fair)))

(defstruct staging-batch-tx-receipt
  ((status : :symbol) (blocks-total : :fixnum) (fast-blocks : :fixnum) (ip-escaped-blocks : :fixnum)
   (doorbells-rung : :fixnum) (wrs-posted : :fixnum) (harvest-quanta : :fixnum) (raw-bytes-total : :fixnum)
   (wire-bytes-total : :fixnum) (shannon-bytes-saved : :fixnum) (receipts : :vector))
  id: tao3k/kontinuum#staging-batch-tx-receipt final: #t)

(defstruct staging-batch-workbook
  ((bcls : :s32vector) (offs : :s32vector) (tkts : :s32vector) (flens : :s32vector)
   (cqes : :s32vector) (tkt-act : :u8vector) (fnv-hi : :u32vector) (fnv-lo : :u32vector)
   (bufs : :vector) (b0-bufs : :vector) (pld : :u8vector) (lens : :s32vector) (poffs : :vector) (done : :u8vector) (pool-slot : :fixnum))
  id: tao3k/kontinuum#staging-batch-workbook final: #t)

(def (%new-batch-workbook (slot : :fixnum := -1)) => staging-batch-workbook
  (make-staging-batch-workbook
    (make-s32vector 32 -1) (make-s32vector 32 -1) (make-s32vector 32 -1) (make-s32vector 32 0)
    (make-s32vector 32 -1) (make-u8vector 32 0) (make-u32vector 32 0) (make-u32vector 32 0)
    (make-vector 32 #f) (make-vector 32 #f) (make-u8vector 32 0) (make-s32vector 32 0) (make-vector 32 +staging-envelope-bytes+) (make-u8vector 32 0) slot))

(def +batch-b0-frame-bytes+ (staging-bucket-frame-bytes 0))
;; Lazily populated per-workbook Bucket-0 (`4 KiB`) L2-hot scratch buffer (0 slab-pool CAS/churn).
(def (%wb-b0-buf! (wb : staging-batch-workbook) (j : :fixnum)) => :u8vector
  (let* ((bv (staging-batch-workbook-b0-bufs wb)) (cur (##vector-ref bv j)))
    (if (u8vector? cur) (:- cur :u8vector)
      (let ((nb (make-u8vector +batch-b0-frame-bytes+))) (##vector-set! bv j nb) nb))))

(def %wb-slots (make-vector +batch-workbook-pool-cap+ #f))
(def %wb-busy  (make-vector +batch-workbook-pool-cap+ #f))
(let ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8))))
  (let init-wb ((i 0))
    (when (fx< i +batch-workbook-pool-cap+)
      (let* ((cell (##still-copy (make-vector clw 0))) (b (##still-copy (make-atomic-fxbox 0))))
        (##unchecked-structure-set! b cell 1 #f #f) (vector-set! %wb-busy i (:- b AtomicFxBox)))
      (init-wb (fx+ i 1)))))
(def %wb-hits-af         (make-atomic-fxbox 0))
(def %wb-misses-af       (make-atomic-fxbox 0))
(def %batch-smp-active-af (make-atomic-fxbox 0))
(def %batch-inflight-af  (make-atomic-fxbox 0))

(def (%batch-run-smp-slices! (k : :fixnum) (slice-fn : :procedure)) => :void
  (let ((procs (##current-vm-processor-count)))
    (if (and (##fx>= procs 2) (##fx>= k 16) (##fx<= (atomic-fxbox-ref %batch-inflight-af (memory-order acquire)) 1)
             (##fx= (atomic-fxbox-compare-and-swap! %batch-smp-active-af 0 1 (memory-order acquire-release)) 0))
      (with-cleanup-fast (atomic-fxbox-set! %batch-smp-active-af 0 (memory-order release))
        (let* ((nw (fxmin 4 procs)) (ts (make-vector (##fx- nw 1) #f)))
          (let sp ((w 1))
            (when (##fx< w nw)
              (##vector-set! ts (##fx- w 1)
                (spawn slice-fn (##fxquotient (##fx* w k) nw) (##fxquotient (##fx* (##fx+ w 1) k) nw)))
              (sp (##fx+ w 1))))
          (slice-fn 0 (##fxquotient k nw))
          (let jn ((i 0)) (when (##fx< i (##fx- nw 1)) (thread-join! (##vector-ref ts i)) (jn (##fx+ i 1))))))
      (slice-fn 0 k)))
  (void))

;; Lock-free topology-sized cache-line-isolated thread-hash-striped workbook pool.
(def (%acquire-batch-workbook!) => staging-batch-workbook
  (let ((start (##fxand (:- (eq?-hash (current-thread)) :fixnum) +batch-workbook-pool-mask+)))
    (let scan ((step 0)) => staging-batch-workbook
      (if (##fx>= step +batch-workbook-pool-cap+)
        (begin (atomic-fxbox-fetch-add! %wb-misses-af 1 (memory-order relaxed)) (%new-batch-workbook -1))
        (let* ((idx (##fxand (##fx+ start step) +batch-workbook-pool-mask+))
               (bf  (:- (##vector-ref %wb-busy idx) AtomicFxBox)))
          (if (##fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
            (let ((cur (##vector-ref %wb-slots idx)))
              (if (staging-batch-workbook? cur)
                (begin (atomic-fxbox-fetch-add! %wb-hits-af 1 (memory-order relaxed)) (:- cur staging-batch-workbook))
                (let ((fresh (%new-batch-workbook idx)))
                  (##vector-set! %wb-slots idx fresh)
                  (atomic-fxbox-fetch-add! %wb-misses-af 1 (memory-order relaxed)) fresh)))
            (scan (##fx+ step 1))))))))

(def (%release-batch-workbook! (wb : staging-batch-workbook)) => :void
  (let ((bufs (staging-batch-workbook-bufs wb)) (idx (staging-batch-workbook-pool-slot wb)))
    (let clr ((i 0)) (when (##fx< i 32) (##vector-set! bufs i #f) (clr (##fx+ i 1))))
    (when (and (##fx>= idx 0) (##fx< idx +batch-workbook-pool-cap+))
      (atomic-fxbox-set! (:- (##vector-ref %wb-busy idx) AtomicFxBox) 0 (memory-order release))))
  (void))

(def (staging-batch-workbook-pool-stats) => :list
  (let ((pooled (let lp ((i 0) (c 0))
                  (if (##fx>= i +batch-workbook-pool-cap+) c
                    (lp (##fx+ i 1)
                        (if (and (staging-batch-workbook? (##vector-ref %wb-slots i))
                                 (##fx= (atomic-fxbox-ref (:- (##vector-ref %wb-busy i) AtomicFxBox) (memory-order acquire)) 0))
                          (##fx+ c 1) c))))))
    `((pooled . ,pooled)
      (hits . ,(atomic-fxbox-ref %wb-hits-af (memory-order acquire)))
      (misses . ,(atomic-fxbox-ref %wb-misses-af (memory-order acquire))))))

(def (%batch-tag-hash32 (tag : :string)) => :fixnum
  (let ((h (fnv64-string tag))) (if (fixnum? h) (fxand h #xFFFFFFFF) (:- (bitwise-and h #xFFFFFFFF) :fixnum))))

(def (%batch-stamp-slab-prefix! (buf : :u8vector) (base : :fixnum) (sid : :fixnum) (bidx : :fixnum) (th : :fixnum) (wlen : :fixnum)) => :void
  (u8-put-u32-le! buf base (fxand sid #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 4) (fxand bidx #xFFFFFFFF))
  (u8-put-u32-le! buf (fx+ base 8) th)
  (u8-put-u32-le! buf (fx+ base 12) wlen)
  (void))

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
                    (s32vector-set! cqes-out i st)
                    (##u8vector-set! tkt-active i 0)
                    (set! remaining (##fx- remaining 1)))))
              (scan (##fx+ i 1))))
          (cond ((##fx<= remaining 0) quanta)
                ((##fx>= attempt +batch-coop-max-yields+) quanta)
                (else (thread-yield!) (loop (##fx+ attempt 1)))))))))

(def (%u32-limbs->u64 (hi : :fixnum) (lo : :fixnum)) => :integer
  (if (##fx= hi 0) lo (bitwise-ior (arithmetic-shift hi 32) lo)))

;; Single-pass zero-copy direct-into-staging-ring TX encoder & 32:1 chained-WR transmitter.
;; Eliminates `t.tx-scratch-pool` acquire/encode/copy/release completely on `sbuf`-backed rings.
(def (%batch-send-encoded-kv-direct-sbuf!
       (tr : staging-ensemble-wire-transport) (sbuf : :u8vector) (n : :fixnum)
       (peer-did : :string) (tag : :string) (stream-id : :fixnum) (block-idx-base : :fixnum)
       (stratum : :symbol) (slabs-vec : :vector) (risk-mnats : :integer)
       (peer-slot-override : :t) (chunk-cap : :fixnum) (collect-receipts? : :boolean)
       (out-offs-opt : :t) (out-flens-opt : :t)
       (src-offs-opt : :t) (src-len-opt : :fixnum) (post-encode-verify-fn : :t)
       (on-fast-chunk-ready : :t := #f)) => staging-batch-tx-receipt
  (using ((t tr :- staging-ensemble-wire-transport)
          (e t.staging-ep :- staging-transport-endpoint))
    (let ((wb (%acquire-batch-workbook!)))
      (atomic-fxbox-fetch-add! %batch-inflight-af 1 (memory-order relaxed))
      (with-cleanup-fast
        (begin (atomic-fxbox-fetch-add! %batch-inflight-af -1 (memory-order relaxed)) (%release-batch-workbook! wb))
        (using (w wb :- staging-batch-workbook)
          (let* ((has-so? (and (s32vector? src-offs-opt) (fx>= src-len-opt 0)))
                 (bcls-all (if (fx<= n 32) w.bcls (make-s32vector n -1)))
                 (rcpts    (if collect-receipts? (make-vector n #f) '#()))
                 ;; Pre-validate ALL `n` blocks BEFORE acquiring any TX slot or ticket (0 phantom MMIO).
                 (oversize?
                  (let vlp ((i 0))
                    (if (##fx>= i n) #f
                      (let* ((rlen (if has-so? src-len-opt (##u8vector-length (:- (##vector-ref slabs-vec i) :u8vector))))
                             (plen (##fx+ +staging-raw-slab-prefix-bytes+ (staging-kv-encoded-size stratum rlen)))
                             (bcls (staging-select-bucket-class plen)))
                        (if (##fx< bcls 0) #t
                          (begin (s32vector-set! bcls-all i bcls) (vlp (##fx+ i 1)))))))))
            (if oversize?
              (begin
                (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                (make-staging-batch-tx-receipt 'fail-closed-oversize n 0 0 0 0 0 0 0 0 rcpts))
              (let* ((slot   (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
                               (:- peer-slot-override :fixnum) (staging-wire-transport-peer-slot tr peer-did)))
                     (thash  (%batch-tag-hash32 tag))
                     (eseq0  (atomic-fxbox-fetch-add! t.epoch-seq-af n (memory-order acquire-release)))
                     (cap    (fxmax 1 (fxmin +staging-batch-max-wrs+ chunk-cap)))
                     (quant? (and (memq stratum '(active calm ultra-calm)) #t)))
                (let-values (((db0 wr0 _cf0) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                  (let ((fast-cnt 0) (esc-cnt 0) (rej-cnt 0) (harv-q 0)
                        (raw-tot 0) (wire-tot 0) (seqlock-abort? #f) (cb-abort? #f))
                    (let chunk-lp ((base 0))
                      (when (and (##fx< base n) (not seqlock-abort?) (not cb-abort?))
                        (let* ((eff-cap (%batch-effective-chunk-cap e.fast-geometry (s32vector-ref bcls-all base) cap))
                               (k (fxmin eff-cap (fx- n base)))
                               (leased 0))
                          (let init ((j 0))
                            (when (##fx< j k)
                              (s32vector-set! w.offs j -1) (s32vector-set! w.tkts j -1)
                              (s32vector-set! w.cqes j -1) (s32vector-set! w.lens j -1)
                              (##u8vector-set! w.tkt-act j 0) (##u8vector-set! w.done j 0)
                              (init (##fx+ j 1))))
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
                            (let ((max-wait (if (procedure? on-fast-chunk-ready) +batch-coop-max-yields+ 256)))
                              (let retry-acq ((tries 0))
                                (let acq ((j 0))
                                  (when (##fx< j k)
                                    (let* ((idx  (##fx+ base j)) (bcls (s32vector-ref bcls-all idx))
                                           (off  (staging-arena-acquire-tx-offset! e.fast-geometry bcls)))
                                      (when (##fx>= off 0)
                                        (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
                                          (if (##fx< tkt 0)
                                            (staging-arena-release-tx-offset! e.fast-geometry bcls off)
                                            (begin
                                              (s32vector-set! w.offs j off) (s32vector-set! w.tkts j tkt)
                                              (s32vector-set! w.flens j (staging-bucket-frame-bytes bcls))
                                              (##u8vector-set! w.tkt-act j 1)
                                              (set! leased (##fx+ j 1)) (acq (##fx+ j 1)))))))))
                                (when (and (##fx= leased 0) (##fx< tries max-wait))
                                  ;; Lock-free Herlihy-Shavit cooperative helping: drain peer CQEs so holders release TX slots faster.
                                  (when (##fx= (##fxand tries 7) 7)
                                    (oneshot-ticket-harvest-batch! e.ticket-bank e.fast-harvest-fn +interconnect-max-harvest-budget+))
                                  (thread-yield!) (retry-acq (##fx+ tries 1)))))
                            (if (##fx> leased 0)
                              (begin
                                ;; Stage 1: Single-pass direct encode from Prefill Arena -> leased `sbuf[off + 80 ..]`.
                                (let ((raw-chunk (if has-so? (##fx* leased src-len-opt)
                                                   (let rlp0 ((j 0) (acc 0))
                                                     (if (##fx>= j leased) acc
                                                       (rlp0 (##fx+ j 1)
                                                             (##fx+ acc (##u8vector-length (:- (##vector-ref slabs-vec (##fx+ base j)) :u8vector))))))))
                                      (enc-slice!
                                        (lambda (s e-idx)
                                          (let elp ((j s))
                                            (when (##fx< j e-idx)
                                              (let* ((idx     (##fx+ base j))
                                                     (slab    (:- (##vector-ref slabs-vec idx) :u8vector))
                                                     (soff    (if has-so? (s32vector-ref (:- src-offs-opt :s32vector) idx) 0))
                                                     (rlen    (if has-so? src-len-opt (##u8vector-length slab)))
                                                     (off     (s32vector-ref w.offs j))
                                                     (pbase   (##fx+ off +staging-envelope-bytes+))
                                                     (written (staging-kv-encode-into!
                                                                stratum slab soff rlen sbuf
                                                                (##fx+ pbase +staging-raw-slab-prefix-bytes+))))
                                                (when (##fx>= written 0)
                                                  (%batch-stamp-slab-prefix! sbuf pbase stream-id (##fx+ block-idx-base idx) thash written)
                                                  (s32vector-set! w.lens j (##fx+ +staging-raw-slab-prefix-bytes+ written))))
                                              (elp (##fx+ j 1)))))))
                                  (if (and quant? (##fx>= raw-chunk +batch-smp-quant-min-bytes+))
                                    (%batch-run-smp-slices! leased enc-slice!)
                                    (enc-slice! 0 leased)))
                                ;; Stage 2: Fail-Closed Pre-Post Seqlock Fence BEFORE FNV/KWAV commit or any doorbell!
                                (if (and (procedure? post-encode-verify-fn) (not (post-encode-verify-fn)))
                                  (set! seqlock-abort? #t)
                                  (let ((chunk-bytes 0))
                                    (let vlp ((j 0))
                                      (when (##fx< j leased)
                                        (let* ((idx  (##fx+ base j))
                                               (rlen (if has-so? src-len-opt (##u8vector-length (:- (##vector-ref slabs-vec idx) :u8vector))))
                                               (plen (s32vector-ref w.lens j))
                                               (mpay (staging-bucket-max-payload (s32vector-ref bcls-all idx))))
                                          (when (or (##fx< plen +staging-raw-slab-prefix-bytes+) (##fx> plen mpay))
                                            (error "%batch-send-encoded-kv-direct-sbuf!: encode failed" stratum j plen mpay))
                                          (set! raw-tot (##fx+ raw-tot rlen))
                                          (set! wire-tot (##fx+ wire-tot (##fx- plen +staging-raw-slab-prefix-bytes+)))
                                          (set! chunk-bytes (##fx+ chunk-bytes plen)))
                                        (vlp (##fx+ j 1))))
                                    ;; Stage 3: L1-hot zero-bignum FNV-64 + direct 64B KWAV pack in `sbuf[off .. off + 63]`.
                                    (let ((seal-slice!
                                            (lambda (s e-idx)
                                              (let slp ((j s))
                                                (when (##fx< j e-idx)
                                                  (let* ((idx  (##fx+ base j))
                                                         (off  (s32vector-ref w.offs j))
                                                         (plen (s32vector-ref w.lens j)))
                                                    (let-values (((hi lo)
                                                                  (staging-compute-payload-fnv64-limbs
                                                                    sbuf (##fx+ off +staging-envelope-bytes+) plen)))
                                                      (u32vector-set! w.fnv-hi j hi)
                                                      (u32vector-set! w.fnv-lo j lo)
                                                      (staging-pack-capsule-header-limbs!
                                                        sbuf off (s32vector-ref bcls-all idx) +staging-kind-pd-capsule+
                                                        slot plen 1 (+ eseq0 idx) risk-mnats 0 0 hi lo 0)))
                                                  (slp (##fx+ j 1)))))))
                                      (if (##fx>= chunk-bytes +batch-smp-min-bytes+) (%batch-run-smp-slices! leased seal-slice!) (seal-slice! 0 leased)))
                                    ;; Stage 4: 32:1 Chained-WR Doorbell Post.
                                    (let ((posted 0))
                                      (let plp ((j 0))
                                        (when (##fx< j leased)
                                          (let* ((bcls  (s32vector-ref bcls-all (##fx+ base j)))
                                                 (flags (if (##fx< j (##fx- leased 1))
                                                          (##fxior bcls +interconnect-post-defer-doorbell+) bcls))
                                                 (rc    (interconnect-ep-post-doorbell!
                                                          e.fast-ep flags slot (s32vector-ref w.offs j)
                                                          (s32vector-ref w.flens j) (s32vector-ref w.tkts j))))
                                            (if (##fx= rc +interconnect-status-ok+)
                                              (begin (set! posted (##fx+ posted 1)) (plp (##fx+ j 1)))
                                              (let ((deflect? (or (##fx= rc +interconnect-status-qp-cap-evict+)
                                                                  (##fx= rc +interconnect-status-ring-full+))))
                                                (when deflect?
                                                  (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed)))
                                                (let rtk ((m j))
                                                  (when (##fx< m leased)
                                                    (when (##fx= (##u8vector-ref w.tkt-act m) 1)
                                                      (oneshot-ticket-release! e.ticket-bank (s32vector-ref w.tkts m))
                                                      (##u8vector-set! w.tkt-act m 0))
                                                    (##u8vector-set! w.done m (if deflect? 3 2))
                                                    (when (not deflect?)
                                                      (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                                      (when collect-receipts?
                                                        (##vector-set! rcpts (##fx+ base m)
                                                          (make-staging-tx-receipt 'fail-closed-integrity 'rejected
                                                            (s32vector-ref bcls-all (##fx+ base m))
                                                            (s32vector-ref w.offs m) (s32vector-ref w.flens m) (+ eseq0 base m))))
                                                      (set! rej-cnt (##fx+ rej-cnt 1)))
                                                    (rtk (##fx+ m 1)))))))))
                                      ;; Stage 5: CQE Harvest + Release All Tickets Before Escape / Loopback Callback.
                                      (let ((chunk-fast 0) (chunk-rej 0))
                                        (when (##fx> posted 0)
                                          (set! harv-q (##fx+ harv-q
                                            (%batch-await-all-tickets! e.ticket-bank e.fast-harvest-fn w.tkts posted w.cqes w.tkt-act)))
                                          (let rlp ((j 0))
                                            (when (##fx< j posted)
                                              (let* ((idx  (##fx+ base j)) (cqe (s32vector-ref w.cqes j))
                                                     (bcls (s32vector-ref bcls-all idx)))
                                                (when (##fx= (##u8vector-ref w.tkt-act j) 1)
                                                  (oneshot-ticket-release! e.ticket-bank (s32vector-ref w.tkts j))
                                                  (##u8vector-set! w.tkt-act j 0))
                                                (cond
                                                  ((##fx= cqe +interconnect-status-ok+)
                                                   (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                                                   (##u8vector-set! w.done j 1)
                                                   (when (and (s32vector? out-offs-opt) (s32vector? out-flens-opt))
                                                     (s32vector-set! (:- out-offs-opt :s32vector) idx (s32vector-ref w.offs j))
                                                     (s32vector-set! (:- out-flens-opt :s32vector) idx (s32vector-ref w.flens j)))
                                                   (when collect-receipts?
                                                     (##vector-set! rcpts idx
                                                       (make-staging-tx-receipt 'ok-fast 'fast-ring bcls
                                                         (s32vector-ref w.offs j) (s32vector-ref w.flens j) (+ eseq0 idx))))
                                                   (set! chunk-fast (##fx+ chunk-fast 1)) (set! fast-cnt (##fx+ fast-cnt 1)))
                                                  ((##fx= cqe +interconnect-status-uc-dropped+)
                                                   (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed))
                                                   (##u8vector-set! w.done j 4))
                                                  (else
                                                   (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                                   (##u8vector-set! w.done j 2)
                                                   (when collect-receipts?
                                                     (##vector-set! rcpts idx
                                                       (make-staging-tx-receipt 'fail-closed-integrity 'rejected bcls
                                                         (s32vector-ref w.offs j) (s32vector-ref w.flens j) (+ eseq0 idx))))
                                                   (set! chunk-rej (##fx+ chunk-rej 1)) (set! rej-cnt (##fx+ rej-cnt 1)))))
                                              (rlp (##fx+ j 1)))))
                                        ;; Lease-held loopback hook: consumer reads `w.offs[0..leased-1]` BEFORE TX slots are released!
                                        (when (and (procedure? on-fast-chunk-ready) (##fx= chunk-fast leased) (##fx= chunk-rej 0))
                                          (unless (on-fast-chunk-ready base leased w.offs w.flens) (set! cb-abort? #t))))
                                      ;; Stage 6: Zero-Copy UC-Drop / 10-QP IP-Escape from STILL-LEASED `sbuf` BEFORE releasing `w.offs`!
                                      (let flp ((j 0))
                                        (when (##fx< j leased)
                                          (let ((ds (##u8vector-ref w.done j)))
                                            (when (or (##fx= ds 3) (##fx= ds 4))
                                              (let* ((idx  (##fx+ base j))
                                                     (bcls (s32vector-ref bcls-all idx))
                                                     (off  (s32vector-ref w.offs j))
                                                     (plen (s32vector-ref w.lens j))
                                                     (fnv  (%u32-limbs->u64 (u32vector-ref w.fnv-hi j) (u32vector-ref w.fnv-lo j)))
                                                     (r    (staging-transport-send-via-ip-escape!
                                                             t.staging-ep bcls +staging-kind-pd-capsule+ slot 1
                                                             (+ eseq0 idx) risk-mnats sbuf plen fnv 0 0
                                                             (if (##fx= ds 4) 'ok-ip-escaped 'ok-ip-deflected)
                                                             (##fx+ off +staging-envelope-bytes+))))
                                                (when collect-receipts? (##vector-set! rcpts idx r))
                                                (if (eq? (staging-tx-receipt-route r) 'ip-escape)
                                                  (set! esc-cnt (##fx+ esc-cnt 1))
                                                  (set! rej-cnt (##fx+ rej-cnt 1))))))
                                          (flp (##fx+ j 1)))))))
                                (unless (or seqlock-abort? cb-abort?) (chunk-lp (##fx+ base leased))))
                              ;; Lease-held loopback cannot bypass `on-fast-chunk-ready` via IP escape: fail closed on exhaustion.
                              (if (procedure? on-fast-chunk-ready)
                                (set! cb-abort? #t)
                                ;; Non-loopback ring saturated after bounded yields: safe scratch-pool IP escape for `k` blocks.
                                (let sat ((j 0))
                                  (when (and (##fx< j k) (not seqlock-abort?))
                                    (let* ((idx  (##fx+ base j))
                                           (slab (:- (##vector-ref slabs-vec idx) :u8vector))
                                           (soff (if has-so? (s32vector-ref (:- src-offs-opt :s32vector) idx) 0))
                                           (rlen (if has-so? src-len-opt (##u8vector-length slab)))
                                           (need (##fx+ +staging-raw-slab-prefix-bytes+ (staging-kv-encoded-size stratum rlen))))
                                      (let-values (((buf pooled?) (slab-pool-acquire! t.tx-scratch-pool need)))
                                        (with-cleanup-fast (when pooled? (slab-pool-release! t.tx-scratch-pool buf))
                                          (let ((written (staging-kv-encode-into! stratum slab soff rlen buf +staging-raw-slab-prefix-bytes+)))
                                            (if (and (procedure? post-encode-verify-fn) (not (post-encode-verify-fn)))
                                              (set! seqlock-abort? #t)
                                              (let ((plen (##fx+ +staging-raw-slab-prefix-bytes+ written)))
                                                (%batch-stamp-slab-prefix! buf 0 stream-id (##fx+ block-idx-base idx) thash written)
                                                (set! raw-tot (##fx+ raw-tot rlen))
                                                (set! wire-tot (##fx+ wire-tot written))
                                                (let ((r (staging-transport-send-capsule!
                                                           t.staging-ep +staging-kind-pd-capsule+ slot 1 (+ eseq0 idx)
                                                           risk-mnats buf plen 0 0 0)))
                                                  (when collect-receipts? (##vector-set! rcpts idx r))
                                                  (cond
                                                    ((eq? (staging-tx-receipt-route r) 'fast-ring) (set! fast-cnt (##fx+ fast-cnt 1)))
                                                    ((eq? (staging-tx-receipt-route r) 'ip-escape) (set! esc-cnt (##fx+ esc-cnt 1)))
                                                    (else (set! rej-cnt (##fx+ rej-cnt 1)))))))))))
                                    (sat (##fx+ j 1)))
                                  (unless seqlock-abort? (chunk-lp (##fx+ base k))))))))))
                    (let-values (((db1 wr1 _cf1) (interconnect-ep-read-doorbell-stats e.fast-ep)))
                      (let ((ok-blocks (fx+ fast-cnt esc-cnt)))
                        (when (and (not seqlock-abort?) (fx> ok-blocks 0))
                          (atomic-fxbox-fetch-add! t.raw-slabs-sent-af ok-blocks (memory-order relaxed))
                          (when (and collect-receipts? (fx> (vector-length rcpts) 0))
                            (let ((last-r (vector-ref rcpts (fx- n 1))))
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
                          harv-q raw-tot wire-tot (fxmax 0 (fx- raw-tot wire-tot)) rcpts)))))))))))))
