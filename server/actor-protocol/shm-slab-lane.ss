;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   ActorDataPlaneLifecycleProtocol
;;;
;;; Same-Host Zero-Copy POSIX `mmap`/SHM Off-Heap Slab Lane with Packed
;;; `(closed-bit | active-ops)` Inline Atomic Drain-Before-Unmap, Inline-Atomic
;;; Parallel Batch Telemetry, and Hardware-Adaptive Worker Sizing
;;; (`server/actor-protocol/shm-slab-lane.ss`, `REQ-NADPLP-1`, `REQ-NADPLP-5`, `REQ-NADPLP-6`).
;;;
;;; Re-exports `branch-lease-lane.ss` for 100% public ABI compatibility.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/offheap-lane-planners
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/server/actor-protocol/ensemble-host)

(export (import: :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane)
        NativeDataPlaneLifecyclePolicy. adaptive-data-plane-max-workers
        +shm-state-free+ +shm-state-writing+ +shm-state-sealed+ +shm-state-retired+
        +shm-unpin-only+ +shm-unpin-retire+ +shm-unpin-recycle+
        shm-slab-ring shm-slab-ring? shm-slab-ring-ptr shm-slab-ring-path
        shm-slab-ring-region-id shm-slab-ring-n-slots shm-slab-ring-slot-bytes
        shm-ring-closed? shm-ring-active-ops open-shm-slab-ring! close-shm-slab-ring!
        shm-ring-slot-file-offset shm-ring-slot-ptr-addr shm-ring-slot-word-parts
        shm-ring-acquire-write! shm-ring-abort-write! shm-ring-publish-bytes!
        shm-ring-publish-pattern! shm-ring-publish-and-notify!
        shm-ring-publish-pattern-and-notify! shm-ring-seal-raw! shm-ring-seal-raw-and-notify!
        shm-ring-acquire-seal-raw-batch! shm-ring-fill-seal-batch!
        shm-ring-seal-raw-batch-and-notify! shm-ring-fill-batch-and-notify!
        shm-ring-consume-batch! shm-ring-fill-seal-batch-par!
        shm-ring-fill-batch-par-and-notify! shm-ring-consume-batch-par!
        shm-par-choose-workers shm-ring-fill-seal-batch-adaptive!
        shm-ring-consume-batch-adaptive! shm-par-pool-stats
        shm-ring-copy-from-addr-seal! shm-ring-copy-to-addr! shm-ring-try-pin!
        shm-ring-unpin! shm-ring-try-recycle! shm-ring-reclaim-unpinned!
        shm-ring-verify-digest64? shm-ring-read-copy! shm-ring-with-pinned-desc
        shm-ring-pin-and-verify! shm-ring-digest64-u8 shm-ring-digest64-scalar-u8
        shm-ring-digest-hw? shm-ring-four-domain-reclaimable? shm-ring-stats)

(def %posix-mmap-ops %still-shm-mmap-ops)
(def %shm-closed-bit  #x40000000)
(def %shm-active-mask #x3FFFFFFF)

;; POO policy prototype for hardware-adaptive data-plane worker sizing (`REQ-NADPLP-5`).
(.def (NativeDataPlaneLifecyclePolicy. self)
  namespace:           'server/actor-protocol
  feature:             'actor-data-plane-lifecycle-protocol
  min-workers:         1
  reserve-os-cores:    1
  small-host-cap:      4
  pressure-warn-pct:   60
  pressure-stop-pct:   80)

(def (adaptive-data-plane-max-workers
       policy: (pol : :t := NativeDataPlaneLifecyclePolicy.)
       hardware-sample: (hw-opt :? adaptive-hardware-sample := #f))
  => :fixnum
  (let* ((hw     (or hw-opt (probe-adaptive-actor-hardware)))
         (total  (fx+ (adaptive-hardware-sample-pcores hw)
                      (adaptive-hardware-sample-ecores hw)))
         (min-w  (:- (.@ pol min-workers) :fixnum))
         (small  (:- (.@ pol small-host-cap) :fixnum))
         (resv   (:- (.@ pol reserve-os-cores) :fixnum)))
    (cond
     ((fx<= total min-w) min-w)
     ((fx<= total small) total)
     (else (fxmax min-w (fx- total resv))))))

;; Sealed `shm-slab-ring` with 128B-isolated packed `(closed-bit | active-ops)`
;; inline atomic lifecycle word + lock-free `Completion` Drain-Before-Unmap.
(defstruct shm-slab-ring
  ((ptr         : :t)
   (path        : :string)
   (region-id   : :fixnum)
   (n-slots     : :fixnum)
   (slot-bytes  : :fixnum)
   (owner?      : :boolean)
   (drain-compl : Completion)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum) (pad-h :- :fixnum)
   (lifecycle-word :- :fixnum)
   (pad-i :- :fixnum) (pad-j :- :fixnum) (pad-k :- :fixnum) (pad-l :- :fixnum)
   (pad-m :- :fixnum) (pad-n :- :fixnum) (pad-o :- :fixnum) (pad-p :- :fixnum))
  final: #t)

(def (shm-ring-closed? (r : shm-slab-ring)) => :boolean
  (not (fx= (fxand (:- (struct-atomic-ref shm-slab-ring r lifecycle-word acquire) :fixnum)
                   %shm-closed-bit)
            0)))

(def (shm-ring-active-ops (r : shm-slab-ring)) => :fixnum
  (fxand (:- (struct-atomic-ref shm-slab-ring r lifecycle-word acquire) :fixnum)
         %shm-active-mask))

(def (%shm-try-enter! (r : shm-slab-ring)) => :boolean
  (let cas-lp ()
    (let ((cur (:- (struct-atomic-ref shm-slab-ring r lifecycle-word acquire) :fixnum)))
      (if (not (fx= (fxand cur %shm-closed-bit) 0))
        #f
        (let* ((nxt  (fx+ cur 1))
               (prev (:- (struct-atomic-cas! shm-slab-ring r lifecycle-word cur nxt acquire-release) :fixnum)))
          (if (fx= prev cur) #t (cas-lp)))))))

(def (%shm-exit! (r : shm-slab-ring)) => :void
  (let cas-lp ()
    (let* ((cur  (:- (struct-atomic-ref shm-slab-ring r lifecycle-word acquire) :fixnum))
           (act  (fxand cur %shm-active-mask))
           (nxt  (fxior (fxand cur %shm-closed-bit) (fxmax 0 (fx- act 1))))
           (prev (:- (struct-atomic-cas! shm-slab-ring r lifecycle-word cur nxt acquire-release) :fixnum)))
      (if (fx= prev cur)
        (when (and (not (fx= (fxand nxt %shm-closed-bit) 0))
                   (fx= (fxand nxt %shm-active-mask) 0))
          (completion-try-post! (&shm-slab-ring-drain-compl r) 'drained))
        (cas-lp))))
  (void))

(def (%with-open-ring (r : shm-slab-ring) (fn : :procedure))
  (unless (%shm-try-enter! r)
    (error "shm-slab-ring already closed" (&shm-slab-ring-path r)))
  (unwind-protect
    (fn (&shm-slab-ring-ptr r))
    (%shm-exit! r)))

(def (open-shm-slab-ring! (path : :string)
                          region-id: (region-id : :fixnum := 1)
                          n-slots: (n-slots : :fixnum := 256)
                          slot-bytes: (slot-bytes : :fixnum := 65536)
                          create?: (create? : :boolean := #t))
  => shm-slab-ring
  (let ((ptr (shm-engine-open! %posix-mmap-ops path region-id n-slots slot-bytes create?)))
    (unless ptr
      (error (if create? "shm-engine-open! create failed" "shm-engine-open! attach failed")
             path region-id n-slots slot-bytes))
    (make-shm-slab-ring
      ptr path (shm-engine-region-id ptr) (shm-engine-n-slots ptr)
      (shm-engine-slot-bytes ptr) create? (make-completion 'kont-shm-drain)
      0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (close-shm-slab-ring! (r : shm-slab-ring)
                           unlink?: (unlink? : :boolean := #f)) => :void
  (let ((winner?
         (let cas-lp ()
           (let ((cur (:- (struct-atomic-ref shm-slab-ring r lifecycle-word acquire) :fixnum)))
             (if (not (fx= (fxand cur %shm-closed-bit) 0))
               #f
               (let* ((nxt  (fxior cur %shm-closed-bit))
                      (prev (:- (struct-atomic-cas! shm-slab-ring r lifecycle-word cur nxt acquire-release) :fixnum)))
                 (if (fx= prev cur)
                   (begin
                     (when (fx= (fxand cur %shm-active-mask) 0)
                       (completion-try-post! (&shm-slab-ring-drain-compl r) 'drained))
                     #t)
                   (cas-lp))))))))
    (when winner?
      (completion-wait! (&shm-slab-ring-drain-compl r))
      (shm-engine-close! (&shm-slab-ring-ptr r) unlink?)))
  (void))

(def (shm-ring-slot-file-offset (r : shm-slab-ring) (slot-idx : :fixnum))
  (%with-open-ring r (lambda (ptr) (shm-engine-slot-file-offset ptr slot-idx))))

(def (shm-ring-slot-ptr-addr (r : shm-slab-ring) (slot-idx : :fixnum))
  (%with-open-ring r (lambda (ptr) (shm-engine-slot-ptr-addr ptr slot-idx))))

(def (shm-ring-slot-word-parts (r : shm-slab-ring) (slot-idx : :fixnum))
  (let ((w (%with-open-ring r (lambda (ptr) (shm-engine-slot-word ptr slot-idx)))))
    (values (:- (bitwise-and (arithmetic-shift w -62) #x3) :fixnum)
            (:- (bitwise-and (arithmetic-shift w -48) #x3fff) :fixnum)
            (bitwise-and w #xffffffffffff))))

(def (shm-ring-acquire-write! (r : shm-slab-ring) (scratch2 :? :t := #f))
  (%with-open-ring r (lambda (ptr) (shm-engine-acquire-write! ptr))))

(def (shm-ring-abort-write! (r : shm-slab-ring) (slot-idx : :fixnum) epoch) => :boolean
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-abort-write! ptr slot-idx epoch))) :boolean))

(def (shm-ring-publish-bytes! (r : shm-slab-ring) (src : :u8vector)
                              stream-id: (stream-id : :fixnum := 0)
                              block-idx: (block-idx : :fixnum := 0)
                              len: (len : :fixnum := -1)
                              audit-0ulp?: (audit-0ulp? : :boolean := #t)
                              scratch: (scratch :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let ((n (if (fx< len 0) (u8vector-length src) len)))
        (let-values (((sl ep) (shm-engine-acquire-write! ptr)))
          (if (not sl)
            #f
            (let ((dig (shm-engine-write-seal! ptr sl ep src n stream-id block-idx audit-0ulp?)))
              (if dig
                (vector ep (&shm-slab-ring-region-id r) sl 0 n dig stream-id block-idx)
                (begin (shm-engine-abort-write! ptr sl ep) #f)))))))))

(def (shm-ring-publish-pattern! (r : shm-slab-ring) (seed-byte : :fixnum) (len : :fixnum)
                                stream-id: (stream-id : :fixnum := 0)
                                block-idx: (block-idx : :fixnum := 0)
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                scratch: (scratch :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let-values (((sl ep) (shm-engine-acquire-write! ptr)))
        (if (not sl)
          #f
          (let ((dig (shm-engine-fill-seal! ptr sl ep seed-byte len stream-id block-idx audit-0ulp?)))
            (if dig
              (vector ep (&shm-slab-ring-region-id r) sl 0 len dig stream-id block-idx)
              (begin (shm-engine-abort-write! ptr sl ep) #f))))))))

(def (%notify-desc! (ehost : ensemble-actor-host) (peer-did : :string)
                    (actor-name : :string) (desc : :vector) (seqno : :fixnum))
  (let ((item (encode-fast-rpc-shm-desc
                actor-name
                (shm-desc-epoch desc) (shm-desc-region-id desc)
                (shm-desc-slot-idx desc) (shm-desc-byte-off desc)
                (shm-desc-byte-len desc) (shm-desc-digest64 desc)
                (shm-desc-stream-id desc) (shm-desc-block-idx desc)
                seqno +frpc-flag-oneway+)))
    (ensemble-host-send-fast-rpc! ehost peer-did item)
    desc))

(def (shm-ring-publish-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                   (peer-did : :string) (actor-name : :string)
                                   (src : :u8vector)
                                   stream-id: (stream-id : :fixnum := 0)
                                   block-idx: (block-idx : :fixnum := 0)
                                   len: (len : :fixnum := -1)
                                   audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                   seqno: (seqno : :fixnum := 0)
                                   scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-bytes! r src stream-id: stream-id block-idx: block-idx
                                       len: len audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

(def (shm-ring-publish-pattern-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                           (peer-did : :string) (actor-name : :string)
                                           (seed-byte : :fixnum) (len : :fixnum)
                                           stream-id: (stream-id : :fixnum := 0)
                                           block-idx: (block-idx : :fixnum := 0)
                                           audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                           seqno: (seqno : :fixnum := 0)
                                           scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-pattern! r seed-byte len stream-id: stream-id block-idx: block-idx
                                         audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

(def (shm-ring-seal-raw! (r : shm-slab-ring) (slot-idx : :fixnum) epoch (len : :fixnum)
                         stream-id: (stream-id : :fixnum := 0)
                         block-idx: (block-idx : :fixnum := 0)
                         audit-0ulp?: (audit-0ulp? : :boolean := #f)
                         scratch: (scratch :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let ((dig (shm-engine-seal-raw! ptr slot-idx epoch len stream-id block-idx audit-0ulp?)))
        (if dig
          (vector epoch (&shm-slab-ring-region-id r) slot-idx 0 len dig stream-id block-idx)
          (begin (shm-engine-abort-write! ptr slot-idx epoch) #f))))))

(def (shm-ring-seal-raw-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                    (peer-did : :string) (actor-name : :string)
                                    (slot-idx : :fixnum) epoch (len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    block-idx: (block-idx : :fixnum := 0)
                                    audit-0ulp?: (audit-0ulp? : :boolean := #f)
                                    seqno: (seqno : :fixnum := 0)
                                    scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-seal-raw! r slot-idx epoch len
                                  stream-id: stream-id block-idx: block-idx
                                  audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

;; --- Batch Seal / Notify / Consume ---

(def (shm-ring-acquire-seal-raw-batch! (r : shm-slab-ring) (count : :fixnum) (byte-len : :fixnum)
                                       stream-id: (stream-id : :fixnum := 0)
                                       base-block-idx: (b0 : :fixnum := 0)
                                       audit-0ulp?: (audit? : :boolean := #f)
                                       out-u64: (out-opt :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let ((out (or out-opt (make-u64vector (fx* count 4)))))
        (and (shm-engine-seal-raw-batch! ptr count byte-len stream-id b0 audit? out) out)))))

(def (shm-ring-fill-seal-batch! (r : shm-slab-ring) (count : :fixnum)
                                (seed-base : :fixnum) (byte-len : :fixnum)
                                stream-id: (stream-id : :fixnum := 0)
                                base-block-idx: (b0 : :fixnum := 0)
                                audit-0ulp?: (audit? : :boolean := #t)
                                out-u64: (out-opt :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let ((out (or out-opt (make-u64vector (fx* count 4)))))
        (and (shm-engine-fill-batch! ptr count seed-base byte-len stream-id b0 audit? out) out)))))

(def (shm-ring-seal-raw-batch-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                          (peer-did : :string) (actor-name : :string)
                                          (count : :fixnum) (byte-len : :fixnum)
                                          stream-id: (stream-id : :fixnum := 0)
                                          base-block-idx: (b0 : :fixnum := 0)
                                          audit-0ulp?: (audit? : :boolean := #f)
                                          out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-acquire-seal-raw-batch! r count byte-len stream-id: stream-id
                                               base-block-idx: b0 audit-0ulp?: audit? out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name (&shm-slab-ring-region-id r) stream-id count out)))
    out))

(def (shm-ring-fill-batch-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                      (peer-did : :string) (actor-name : :string)
                                      (count : :fixnum) (seed-base : :fixnum) (byte-len : :fixnum)
                                      stream-id: (stream-id : :fixnum := 0)
                                      base-block-idx: (b0 : :fixnum := 0)
                                      audit-0ulp?: (audit? : :boolean := #t)
                                      out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-fill-seal-batch! r count seed-base byte-len stream-id: stream-id
                                        base-block-idx: b0 audit-0ulp?: audit? out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name (&shm-slab-ring-region-id r) stream-id count out)))
    out))

(def (shm-ring-consume-batch! (r : shm-slab-ring) (batch : :vector)
                              audit-0ulp?: (audit? : :boolean := #t)
                              auto-recycle?: (rec? : :boolean := #t)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) (&shm-slab-ring-region-id r)))
    0
    (:- (%with-open-ring r
          (lambda (ptr)
            (shm-engine-consume-batch! ptr (shm-batch-count batch) (shm-batch-u64 batch) audit?
                                       (if rec? +shm-unpin-recycle+ +shm-unpin-only+))))
        :fixnum)))

;; --- Inline-Atomic Parallel Batch Telemetry & Adaptive Worker Governor ---

(defstruct %shm-par-telemetry
  ((dispatches     :- :fixnum)
   (total-slices   :- :fixnum)
   (helper-slots   :- :fixnum)
   (clamped-serial :- :fixnum)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum) (pad-h :- :fixnum)
   (pad-i :- :fixnum) (pad-j :- :fixnum) (pad-k :- :fixnum) (pad-l :- :fixnum))
  final: #t)

(defstruct %shm-par-batch-accum
  ((word :- :fixnum))
  final: #t)

(def %shm-par-tel (make-%shm-par-telemetry 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

(defrules %shm-tel-add! ()
  ((_ slot delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref %shm-par-telemetry %shm-par-tel slot relaxed) :fixnum))
            (nxt  (fx+ cur delta))
            (prev (:- (struct-atomic-cas! %shm-par-telemetry %shm-par-tel slot cur nxt relaxed) :fixnum)))
       (if (fx= prev cur) nxt (lp))))))

(def (%shm-accum-add! (acc : %shm-par-batch-accum) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %shm-par-batch-accum acc word relaxed) :fixnum))
           (nxt  (fx+ cur delta))
           (prev (:- (struct-atomic-cas! %shm-par-batch-accum acc word cur nxt relaxed) :fixnum)))
      (if (fx= prev cur) nxt (lp)))))

(def (%shm-should-fanout? (count : :fixnum) (byte-len : :fixnum) (workers : :fixnum)) => :boolean
  (and (fx>= count 2) (fx>= workers 2) (>= (* count byte-len) 1048576)))

(def (%shm-rollback-out! ptr out m)
  (let lp ((j 0))
    (when (fx< j m)
      (let* ((ep (u64vector-ref out (fx* j 4)))
             (sl (:- (bitwise-and (arithmetic-shift (u64vector-ref out (fx+ (fx* j 4) 1)) -32) #xffffffff) :fixnum)))
        (shm-engine-abort-write! ptr sl ep))
      (lp (fx+ j 1)))))

(def (shm-ring-fill-seal-batch-par! (r : shm-slab-ring) (count : :fixnum)
                                    (seed-base : :fixnum) (byte-len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    base-block-idx: (b0 : :fixnum := 0)
                                    audit-0ulp?: (audit? : :boolean := #t)
                                    workers: (workers :? :fixnum := #f)
                                    out-u64: (out-opt :? :t := #f))
  (%with-open-ring r
    (lambda (ptr)
      (let* ((req-w (or workers (adaptive-data-plane-max-workers)))
             (out   (or out-opt (make-u64vector (fx* (fxmax 1 count) 4) 0))))
        (if (not (%shm-should-fanout? count byte-len req-w))
          (and (shm-engine-fill-batch! ptr count seed-base byte-len stream-id b0 audit? out) out)
          (if (or (fx<= count 0) (fx> byte-len (&shm-slab-ring-slot-bytes r))
                  (fx< (u64vector-length out) (fx* count 4)))
            #f
            (let alp ((i 0))
              (if (fx>= i count)
                (let* ((eff-w (fxmin req-w count))
                       (fail  (make-%shm-par-batch-accum 0)))
                  (%shm-tel-add! dispatches 1)
                  (let ((lanes
                         (parallel-for-each-range!
                           count eff-w
                           (lambda (tid lo hi)
                             (when (fx> tid 0) (%shm-tel-add! helper-slots (fx- hi lo)))
                             (let lp ((k lo))
                               (when (fx< k hi)
                                 (let* ((base (fx* k 4))
                                        (ep   (u64vector-ref out base))
                                        (sl   (:- (bitwise-and (arithmetic-shift (u64vector-ref out (fx+ base 1)) -32)
                                                               #xffffffff) :fixnum))
                                        (bidx (:- (u64vector-ref out (fx+ base 3)) :fixnum))
                                        (dig  (shm-engine-fill-seal! ptr sl ep (fxand (fx+ seed-base k) #xff)
                                                                     byte-len stream-id bidx audit?)))
                                   (if dig
                                     (u64vector-set! out (fx+ base 2) dig)
                                     (begin
                                       (shm-engine-abort-write! ptr sl ep)
                                       (struct-atomic-set! %shm-par-batch-accum fail word 1 release))))
                                 (lp (fx+ k 1))))))))
                    (%shm-tel-add! total-slices lanes))
                  (and (fx= (:- (struct-atomic-ref %shm-par-batch-accum fail word acquire) :fixnum) 0) out))
                (let-values (((sl ep) (shm-engine-acquire-write! ptr)))
                  (if (not sl)
                    (begin (%shm-rollback-out! ptr out i) #f)
                    (let ((base (fx* i 4)))
                      (u64vector-set! out base ep)
                      (u64vector-set! out (fx+ base 1)
                                      (bitwise-ior (arithmetic-shift sl 32) (bitwise-and byte-len #xffffffff)))
                      (u64vector-set! out (fx+ base 2) 0)
                      (u64vector-set! out (fx+ base 3) (fx+ b0 i))
                      (alp (fx+ i 1)))))))))))))

(def (shm-ring-fill-batch-par-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                          (peer-did : :string) (actor-name : :string)
                                          (count : :fixnum) (seed-base : :fixnum) (byte-len : :fixnum)
                                          stream-id: (stream-id : :fixnum := 0)
                                          base-block-idx: (b0 : :fixnum := 0)
                                          audit-0ulp?: (audit? : :boolean := #t)
                                          workers: (workers :? :fixnum := #f)
                                          out-u64: (out-opt :? :t := #f))
  (let ((out (shm-ring-fill-seal-batch-par! r count seed-base byte-len stream-id: stream-id
                                            base-block-idx: b0 audit-0ulp?: audit?
                                            workers: workers out-u64: out-opt)))
    (when out
      (ensemble-host-send-fast-rpc!
        ehost peer-did
        (encode-fast-rpc-shm-desc-batch actor-name (&shm-slab-ring-region-id r) stream-id count out)))
    out))

(def (shm-ring-consume-batch-par! (r : shm-slab-ring) (batch : :vector)
                                  audit-0ulp?: (audit? : :boolean := #t)
                                  auto-recycle?: (rec? : :boolean := #t)
                                  workers: (workers :? :fixnum := #f)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) (&shm-slab-ring-region-id r)))
    0
    (:- (%with-open-ring r
          (lambda (ptr)
            (let* ((req-w (or workers (adaptive-data-plane-max-workers)))
                   (cnt (shm-batch-count batch))
                   (in-u64 (shm-batch-u64 batch))
                   (unpin-mode (if rec? +shm-unpin-recycle+ +shm-unpin-only+)))
              (if (or (fx<= cnt 0) (not (u64vector? in-u64)) (fx< (u64vector-length in-u64) (fx* cnt 4)))
                0
                (let ((sample-len (:- (bitwise-and (u64vector-ref in-u64 1) #xffffffff) :fixnum)))
                  (if (or (not audit?) (not (%shm-should-fanout? cnt sample-len req-w)))
                    (shm-engine-consume-batch! ptr cnt in-u64 audit? unpin-mode)
                    (let* ((eff-w (fxmin req-w cnt))
                           (ok-acc (make-%shm-par-batch-accum 0)))
                      (%shm-tel-add! dispatches 1)
                      (let ((lanes
                             (parallel-for-each-range!
                               cnt eff-w
                               (lambda (tid lo hi)
                                 (when (fx> tid 0) (%shm-tel-add! helper-slots (fx- hi lo)))
                                 (let lp ((k lo) (local-ok 0))
                                   (if (fx>= k hi)
                                     (when (fx> local-ok 0) (%shm-accum-add! ok-acc local-ok))
                                     (let* ((base (fx* k 4))
                                            (ep   (u64vector-ref in-u64 base))
                                            (sl   (:- (bitwise-and (arithmetic-shift (u64vector-ref in-u64 (fx+ base 1)) -32)
                                                                   #xffffffff) :fixnum))
                                            (dig  (u64vector-ref in-u64 (fx+ base 2))))
                                       (if (shm-engine-try-pin! ptr sl ep)
                                         (let ((good? (shm-engine-verify-digest64? ptr sl ep dig #t)))
                                           (shm-engine-unpin! ptr sl (if good? unpin-mode +shm-unpin-recycle+))
                                           (lp (fx+ k 1) (if good? (fx+ local-ok 1) local-ok)))
                                         (lp (fx+ k 1) local-ok)))))))))
                        (%shm-tel-add! total-slices lanes))
                      (:- (struct-atomic-ref %shm-par-batch-accum ok-acc word acquire) :fixnum))))))))
        :fixnum)))

(def (shm-par-choose-workers (count : :fixnum) (byte-len : :fixnum)
                             (pressure-pct : :fixnum)
                             (max-workers :? :fixnum := #f)) => :fixnum
  (let ((cap (or max-workers (adaptive-data-plane-max-workers))))
    (:- (oh-par-choose-workers-pure count byte-len pressure-pct cap) :fixnum)))

(def (shm-ring-fill-seal-batch-adaptive! (r : shm-slab-ring) (count : :fixnum)
                                         (seed-base : :fixnum) (byte-len : :fixnum)
                                         stream-id: (stream-id : :fixnum := 0)
                                         base-block-idx: (b0 : :fixnum := 0)
                                         audit-0ulp?: (audit? : :boolean := #t)
                                         pressure-pct: (press : :fixnum := 0)
                                         max-workers: (maxw :? :fixnum := #f)
                                         out-u64: (out-opt :? :t := #f))
  (let* ((cap (or maxw (adaptive-data-plane-max-workers)))
         (w   (shm-par-choose-workers count byte-len press cap)))
    (when (and (fx= w 1) (fx>= press 80) (%shm-should-fanout? count byte-len cap))
      (%shm-tel-add! clamped-serial 1))
    (shm-ring-fill-seal-batch-par! r count seed-base byte-len
                                   stream-id: stream-id base-block-idx: b0
                                   audit-0ulp?: audit? workers: w out-u64: out-opt)))

(def (shm-ring-consume-batch-adaptive! (r : shm-slab-ring) (batch : :vector)
                                       audit-0ulp?: (audit? : :boolean := #t)
                                       auto-recycle?: (rec? : :boolean := #t)
                                       pressure-pct: (press : :fixnum := 0)
                                       max-workers: (maxw :? :fixnum := #f)) => :fixnum
  (if (not (fx= (shm-batch-region-id batch) (&shm-slab-ring-region-id r)))
    0
    (let* ((cnt (shm-batch-count batch))
           (in-u64 (shm-batch-u64 batch)))
      (if (or (fx<= cnt 0) (not (u64vector? in-u64)) (fx< (u64vector-length in-u64) (fx* cnt 4)))
        0
        (let* ((sample-len (:- (bitwise-and (u64vector-ref in-u64 1) #xffffffff) :fixnum))
               (cap (or maxw (adaptive-data-plane-max-workers)))
               (w   (shm-par-choose-workers cnt sample-len press cap)))
          (when (and (fx= w 1) audit? (fx>= press 80) (%shm-should-fanout? cnt sample-len cap))
            (%shm-tel-add! clamped-serial 1))
          (shm-ring-consume-batch-par! r batch audit-0ulp?: audit? auto-recycle?: rec? workers: w))))))

(def (shm-par-pool-stats) => :list
  `((dispatches . ,(:- (struct-atomic-ref %shm-par-telemetry %shm-par-tel dispatches acquire) :fixnum))
    (total-slices . ,(:- (struct-atomic-ref %shm-par-telemetry %shm-par-tel total-slices acquire) :fixnum))
    (helper-slots . ,(:- (struct-atomic-ref %shm-par-telemetry %shm-par-tel helper-slots acquire) :fixnum))
    (clamped-serial . ,(:- (struct-atomic-ref %shm-par-telemetry %shm-par-tel clamped-serial acquire) :fixnum))))

;; --- Direct Off-Heap Raw Address Copy, Pin & Audit Primitives ---

(def (shm-ring-copy-from-addr-seal! (r : shm-slab-ring) (slot-idx : :fixnum) epoch
                                    src-addr (len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    block-idx: (block-idx : :fixnum := 0)
                                    audit-0ulp?: (audit? : :boolean := #t)
                                    scratch: (scratch :? :t := #f))
  (%with-open-ring r
    (lambda (ptr) (shm-engine-copy-from-addr-seal! ptr slot-idx epoch src-addr len stream-id block-idx audit?))))

(def (shm-ring-copy-to-addr! (r : shm-slab-ring) (slot-idx : :fixnum) epoch
                             dst-addr (max-len : :fixnum)) => :fixnum
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-copy-to-addr! ptr slot-idx epoch dst-addr max-len))) :fixnum))

(def (shm-ring-try-pin! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch) => :boolean
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-try-pin! ptr slot-idx want-epoch))) :boolean))

(def (shm-ring-unpin! (r : shm-slab-ring) (slot-idx : :fixnum)
                      (mode : :fixnum := +shm-unpin-only+)) => :boolean
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-unpin! ptr slot-idx mode))) :boolean))

(def (shm-ring-try-recycle! (r : shm-slab-ring) (slot-idx : :fixnum)) => :boolean
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-try-recycle! ptr slot-idx))) :boolean))

(def (shm-ring-reclaim-unpinned! (r : shm-slab-ring)) => :fixnum
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-reclaim-unpinned! ptr))) :fixnum))

(def (shm-ring-verify-digest64? (r : shm-slab-ring) (slot-idx : :fixnum)
                                want-epoch want-digest64
                                (require-0ulp? : :boolean := #t)) => :boolean
  (:- (%with-open-ring r
        (lambda (ptr) (shm-engine-verify-digest64? ptr slot-idx want-epoch want-digest64 require-0ulp?)))
      :boolean))

(def (shm-ring-read-copy! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch
                          (dst : :u8vector) (max-len : :fixnum := -1)) => :fixnum
  (let ((cap (if (fx< max-len 0) (u8vector-length dst) max-len)))
    (:- (%with-open-ring r (lambda (ptr) (shm-engine-read-copy! ptr slot-idx want-epoch dst cap))) :fixnum)))

(def (shm-ring-pin-and-verify! (r : shm-slab-ring) (desc : :vector)
                               audit-0ulp?: (audit-0ulp? : :boolean := #t))
  (let ((rid  (shm-desc-region-id desc))
        (sl   (shm-desc-slot-idx desc))
        (ep   (shm-desc-epoch desc))
        (dig  (shm-desc-digest64 desc)))
    (cond
     ((not (fx= rid (&shm-slab-ring-region-id r))) (values #f 'region-mismatch))
     ((not (shm-ring-try-pin! r sl ep)) (values #f 'stale-or-unsealed))
     ((and audit-0ulp? (not (shm-ring-verify-digest64? r sl ep dig #t)))
      (shm-ring-unpin! r sl +shm-unpin-recycle+)
      (values #f 'digest-mismatch))
     (else (values #t sl)))))

(def (shm-ring-with-pinned-desc (r : shm-slab-ring) (desc : :vector) thunk
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                auto-recycle?: (auto-recycle? : :boolean := #t))
  (let ((sl   (shm-desc-slot-idx desc))
        (ep   (shm-desc-epoch desc))
        (blen (shm-desc-byte-len desc)))
    (let-values (((ok? why) (shm-ring-pin-and-verify! r desc audit-0ulp?: audit-0ulp?)))
      (if (not ok?)
        (values #f why)
        (let ((unpin-mode (if auto-recycle? +shm-unpin-recycle+ +shm-unpin-only+)))
          (dynamic-wind void
            (lambda () (values #t (thunk r sl ep blen)))
            (lambda () (shm-ring-unpin! r sl unpin-mode))))))))

(def (shm-ring-digest64-u8 (src : :u8vector) (len : :fixnum := -1))
  (crc32c-4lane-digest64 src len))

(def (shm-ring-digest64-scalar-u8 (src : :u8vector) (len : :fixnum := -1))
  (crc32c-4lane-digest64 src len))

(def (shm-ring-digest-hw?) => :boolean #t)

(def (shm-ring-four-domain-reclaimable? (r : shm-slab-ring) (slot-idx : :fixnum)
                                        retire-ep cpu-safe gpu-fence min-parked) => :boolean
  (let ((w (%with-open-ring r (lambda (ptr) (shm-engine-slot-word ptr slot-idx)))))
    (fx= (shm-four-domain-reclaimable-pure retire-ep cpu-safe gpu-fence min-parked w) 1)))

(def (shm-ring-stats (r : shm-slab-ring)) => :list
  (:- (%with-open-ring r (lambda (ptr) (shm-engine-stats ptr))) :list))
