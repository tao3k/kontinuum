;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/residency
;;; Feature:   ActorDataPlaneLifecycleProtocol
;;;
;;; Pipelined Chunk-Overlap Disaggregated Prefill/Decode `Delta-KV` Stream Lane
;;; (`runtime/residency/features/offheap-session/pd-delta-stream.ss`, `REQ-NADPLP-1`, `REQ-NADPLP-6`).
;;;
;;; Extracted from `pd-handoff.ss` (re-exported there for 100% ABI parity):
;;;   - Zero heap-allocated boxed counters: all 5 stream counters + 128B-isolated
;;;     packed `(closed-bit | active-senders)` lifecycle word live inline on the
;;;     sealed `pd-delta-stream` (`final: #t`) struct via `struct-atomic-*`.
;;;   - Lock-free `Completion` Drain-Before-Purge: `pd-delta-stream-abort!` sets
;;;     `closed-bit` via single-winner CAS, awaits all in-flight pushers on
;;;     `drain-compl`, and ONLY THEN runs `pd-slab-stage-purge-stream!` (`0`
;;;     post-abort orphan slabs).

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export pd-delta-stream
        pd-delta-stream?
        make-pd-delta-stream-lane
        pd-delta-stream-closed?
        pd-delta-stream-active-senders
        pd-delta-stream-push-chunk!
        pd-delta-stream-push-shm-raw!
        pd-delta-stream-count
        pd-delta-stream-shm-count
        pd-delta-stream-shm-bytes
        pd-delta-stream-offheap-count
        pd-delta-stream-bytes
        pd-delta-stream-transport
        pd-delta-stream-descriptor
        pd-delta-stream-finish!
        pd-delta-stream-abort!
        run-pd-pipelined-delta-stream!)

(def %pds-closed-bit  #x40000000)
(def %pds-active-mask #x3FFFFFFF)

;; Sealed `pd-delta-stream` with inline atomic counters and 128B-isolated packed
;; `(closed-bit | active-senders)` lifecycle word (`0` heap-boxed counters).
(defstruct pd-delta-stream
  ((ehost       : ensemble-actor-host)
   (d-did       : :string)
   (kv-aname    : :string)
   (stage-id    : :string)
   (stream-id   :- :fixnum)
   (shm-ring    :? shm-slab-ring)
   (audit-0ulp? : :boolean)
   (oh-sess     :? offheap-peer-session)
   (drain-compl : Completion)
   (sent-cnt-slot   :- :fixnum)
   (sent-bytes-slot :- :fixnum)
   (shm-cnt-slot    :- :fixnum)
   (shm-bytes-slot  :- :fixnum)
   (oh-cnt-slot     :- :fixnum)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum) (pad-h :- :fixnum)
   (lifecycle-word :- :fixnum)
   (pad-i :- :fixnum) (pad-j :- :fixnum) (pad-k :- :fixnum) (pad-l :- :fixnum)
   (pad-m :- :fixnum) (pad-n :- :fixnum) (pad-o :- :fixnum) (pad-p :- :fixnum))
  final: #t)

(defrules %pds-fx-add! ()
  ((_ ds slot delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref pd-delta-stream ds slot relaxed) :fixnum))
            (nxt  (fx+ cur delta))
            (prev (:- (struct-atomic-cas! pd-delta-stream ds slot cur nxt relaxed) :fixnum)))
       (if (fx= prev cur) nxt (lp))))))

(defrules %pds-fx-ref ()
  ((_ ds slot)
   (:- (struct-atomic-ref pd-delta-stream ds slot acquire) :fixnum)))

(def (make-pd-delta-stream-lane (ehost : ensemble-actor-host)
                                (d-did : :string)
                                (kv-aname : :string)
                                (stage-id : :string)
                                (stream-id : :fixnum)
                                (ring :? shm-slab-ring)
                                (audit-0ulp? : :boolean)
                                (oh-sess :? offheap-peer-session))
  => pd-delta-stream
  (make-pd-delta-stream
    ehost d-did kv-aname stage-id stream-id ring audit-0ulp? oh-sess
    (make-completion 'kont-pds-drain)
    0 0 0 0 0
    0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

(def (pd-delta-stream-closed? (ds : pd-delta-stream)) => :boolean
  (not (fx= (fxand (:- (struct-atomic-ref pd-delta-stream ds lifecycle-word acquire) :fixnum)
                   %pds-closed-bit)
            0)))

(def (pd-delta-stream-active-senders (ds : pd-delta-stream)) => :fixnum
  (fxand (:- (struct-atomic-ref pd-delta-stream ds lifecycle-word acquire) :fixnum)
         %pds-active-mask))

(def (%pds-try-enter! (ds : pd-delta-stream)) => :boolean
  (let cas-lp ()
    (let ((cur (:- (struct-atomic-ref pd-delta-stream ds lifecycle-word acquire) :fixnum)))
      (if (not (fx= (fxand cur %pds-closed-bit) 0))
        #f
        (let* ((nxt  (fx+ cur 1))
               (prev (:- (struct-atomic-cas! pd-delta-stream ds lifecycle-word cur nxt acquire-release) :fixnum)))
          (if (fx= prev cur) #t (cas-lp)))))))

(def (%pds-exit! (ds : pd-delta-stream)) => :void
  (let cas-lp ()
    (let* ((cur  (:- (struct-atomic-ref pd-delta-stream ds lifecycle-word acquire) :fixnum))
           (act  (fxand cur %pds-active-mask))
           (nxt  (fxior (fxand cur %pds-closed-bit) (fxmax 0 (fx- act 1))))
           (prev (:- (struct-atomic-cas! pd-delta-stream ds lifecycle-word cur nxt acquire-release) :fixnum)))
      (if (fx= prev cur)
        (when (and (not (fx= (fxand nxt %pds-closed-bit) 0))
                   (fx= (fxand nxt %pds-active-mask) 0))
          (completion-try-post! (&pd-delta-stream-drain-compl ds) 'drained))
        (cas-lp))))
  (void))

(def (%pds-claim-close-and-drain! (ds : pd-delta-stream)) => :boolean
  (let ((winner?
         (let cas-lp ()
           (let ((cur (:- (struct-atomic-ref pd-delta-stream ds lifecycle-word acquire) :fixnum)))
             (if (not (fx= (fxand cur %pds-closed-bit) 0))
               #f
               (let* ((nxt  (fxior cur %pds-closed-bit))
                      (prev (:- (struct-atomic-cas! pd-delta-stream ds lifecycle-word cur nxt acquire-release) :fixnum)))
                 (if (fx= prev cur)
                   (begin
                     (when (fx= (fxand cur %pds-active-mask) 0)
                       (completion-try-post! (&pd-delta-stream-drain-compl ds) 'drained))
                     #t)
                   (cas-lp))))))))
    (when winner?
      (completion-wait! (&pd-delta-stream-drain-compl ds)))
    winner?))

;; Lossless transport selection with packed Drain-Before-Purge admission guard.
(def (pd-delta-stream-push-chunk! (ds : pd-delta-stream)
                                  (block-idx : :fixnum)
                                  (raw-bytes : :u8vector)
                                  zero-copy?: (zero-copy? : :boolean := #t))
  => :boolean
  (if (not (%pds-try-enter! ds))
    #f
    (unwind-protect
      (let* ((blen (u8vector-length raw-bytes))
             (ring (&pd-delta-stream-shm-ring ds))
             (osess (&pd-delta-stream-oh-sess ds))
             (eh   (&pd-delta-stream-ehost ds))
             (ddid (&pd-delta-stream-d-did ds))
             (kvan (&pd-delta-stream-kv-aname ds))
             (sid  (&pd-delta-stream-stream-id ds))
             (aud? (&pd-delta-stream-audit-0ulp? ds))
             (tier (offheap-select-transport-tier
                     (and ring (fx<= blen (shm-slab-ring-slot-bytes ring)))
                     (and osess (fx<= blen (shm-slab-ring-slot-bytes (offheap-session-src-ring osess))))
                     (and osess (offheap-session-aead? osess)) #t #t blen 1))
             (sent-shm? (and (eq? tier 'shm-batch)
                             (with-catch
                               (lambda (e)
                                 (display "[pd-delta-stream] shm-ring direct lane failed, falling back: " (host-console-error-port))
                                 (display-exception e (host-console-error-port))
                                 #f)
                               (lambda ()
                                 (and (shm-ring-publish-and-notify!
                                        (:- ring shm-slab-ring) eh ddid kvan raw-bytes
                                        stream-id: sid block-idx: block-idx audit-0ulp?: aud?)
                                      #t)))))
             (sent-oh?  (and (not sent-shm?) (eq? tier 'offheap-aead) osess
                             (with-catch
                               (lambda (e)
                                 (display "[pd-delta-stream] offheap-aead send failed, falling back: " (host-console-error-port))
                                 (display-exception e (host-console-error-port))
                                 #f)
                               (lambda ()
                                 (offheap-session-send-u8!
                                   (:- osess offheap-peer-session) raw-bytes
                                   stream-id: sid block-idx: block-idx))))))
        (cond
         (sent-shm? (%pds-fx-add! ds shm-cnt-slot 1) (%pds-fx-add! ds shm-bytes-slot blen))
         (sent-oh?  (%pds-fx-add! ds oh-cnt-slot 1))
         (else (ensemble-host-send-raw-slab! eh ddid kvan "delta-kv" sid block-idx raw-bytes zero-copy?: zero-copy?)))
        (%pds-fx-add! ds sent-cnt-slot 1)
        (%pds-fx-add! ds sent-bytes-slot blen)
        #t)
      (%pds-exit! ds))))

;; Literal zero-byte-copy publish for an already-resident off-heap `MAP_SHARED` slot.
(def (pd-delta-stream-push-shm-raw! (ds : pd-delta-stream) (slot-idx : :fixnum) epoch
                                    (byte-len : :fixnum) (block-idx : :fixnum))
  => :boolean
  (if (not (%pds-try-enter! ds))
    #f
    (unwind-protect
      (let ((ring (&pd-delta-stream-shm-ring ds)))
        (and ring
             (shm-ring-seal-raw-and-notify!
               (:- ring shm-slab-ring)
               (&pd-delta-stream-ehost ds) (&pd-delta-stream-d-did ds) (&pd-delta-stream-kv-aname ds)
               slot-idx epoch byte-len
               stream-id: (&pd-delta-stream-stream-id ds)
               block-idx: block-idx
               audit-0ulp?: (&pd-delta-stream-audit-0ulp? ds))
             (begin
               (%pds-fx-add! ds shm-cnt-slot 1)
               (%pds-fx-add! ds shm-bytes-slot byte-len)
               (%pds-fx-add! ds sent-cnt-slot 1)
               (%pds-fx-add! ds sent-bytes-slot byte-len)
               #t)))
      (%pds-exit! ds))))

(def (pd-delta-stream-count (ds : pd-delta-stream)) => :fixnum (%pds-fx-ref ds sent-cnt-slot))
(def (pd-delta-stream-shm-count (ds : pd-delta-stream)) => :fixnum (%pds-fx-ref ds shm-cnt-slot))
(def (pd-delta-stream-shm-bytes (ds : pd-delta-stream)) => :fixnum (%pds-fx-ref ds shm-bytes-slot))
(def (pd-delta-stream-offheap-count (ds : pd-delta-stream)) => :fixnum (%pds-fx-ref ds oh-cnt-slot))
(def (pd-delta-stream-bytes (ds : pd-delta-stream)) => :fixnum (%pds-fx-ref ds sent-bytes-slot))

(def (pd-delta-stream-transport (ds : pd-delta-stream)) => :symbol
  (let ((tot (pd-delta-stream-count ds))
        (shm (pd-delta-stream-shm-count ds))
        (oh  (pd-delta-stream-offheap-count ds)))
    (cond ((and (fx> tot 0) (fx= shm tot)) 'shm-zero-copy)
          ((and (fx> tot 0) (fx= oh tot))  'offheap-aead-zero-gc)
          ((fx> shm 0) 'hybrid-shm-mtls)
          ((fx> oh 0)  'hybrid-offheap-mtls)
          (else 'mtls-raw-slab))))

(def (pd-delta-stream-descriptor (ds : pd-delta-stream) (base-desc : :list)) => :list
  (append `((delta-stream-id . ,(&pd-delta-stream-stream-id ds))
            (delta-slab-count . ,(pd-delta-stream-count ds)))
          base-desc))

;; Idempotent clean completion close (drains in-flight senders without purging).
(def (pd-delta-stream-finish! (ds : pd-delta-stream)) => :boolean
  (%pds-claim-close-and-drain! ds))

;; Strict Drain-Before-Purge abort (`REQ-NADPLP-1`): claims close bit once,
;; waits for all in-flight pushers to exit, then purges staged slabs (`0` orphans).
(def (pd-delta-stream-abort! (ds : pd-delta-stream)) => :fixnum
  (if (%pds-claim-close-and-drain! ds)
    (pd-slab-stage-purge-stream! (&pd-delta-stream-stage-id ds) (&pd-delta-stream-stream-id ds))
    0))

;; Execute `chunk-producer` overlapping prefill compute with async `Delta-KV`
;; delivery, finish the stream via Drain-Before-Purge semantics, and invoke `decode-fn`.
(def (run-pd-pipelined-delta-stream! (ds : pd-delta-stream)
                                     (base-desc : :list)
                                     (chunk-producer : :procedure)
                                     (decode-fn : :procedure))
  (let ((ok? #f))
    (unwind-protect
      (begin
        (chunk-producer
          (lambda ((bidx : :fixnum) (u8 : :u8vector) (zc? : :boolean := #t))
            (pd-delta-stream-push-chunk! ds bidx u8 zero-copy?: zc?)))
        (let* ((scnt  (pd-delta-stream-count ds))
               (shmc  (pd-delta-stream-shm-count ds))
               (shmb  (pd-delta-stream-shm-bytes ds))
               (sbts  (pd-delta-stream-bytes ds))
               (xport (pd-delta-stream-transport ds))
               (ddesc (if (fx> scnt 0) (pd-delta-stream-descriptor ds base-desc) base-desc))
               (reply (decode-fn ddesc)))
          (pd-delta-stream-finish! ds)
          (set! ok? #t)
          (values scnt shmc shmb sbts xport reply)))
      (unless ok? (pd-delta-stream-abort! ds)))))
