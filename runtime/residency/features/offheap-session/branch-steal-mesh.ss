;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Process `WSDeque` Speculative Branch Stealing Mesh
;;; (`runtime/residency/features/offheap-session/branch-steal-mesh.ss`, Lever H15).
;;;
;;; Enables lock-free, at-most-once stealing of parked delimited-continuation
;;; `BranchActor` slots across OS processes / TB5 peers over authenticated
;;; Lane-0 mTLS using a fixed **96-byte** Bit-30 opcode-13 (`STEAL_BRANCH`)
;;; frame (fits 42x inside `rx-rpc-scratch`, zero Scheme heap serialization).
;;; Backed by `csrc/core/branch_steal_ops.c` single-winner 64-bit `acq_rel` CAS
;;; (`[state:3 | dirty:1 | gen:16 | race_epoch:44]`):
;;;   - Winning steal immediately detaches local slot to `WATCH-ONLY` (`pins - 1`)
;;;     so 4-domain QSBR never stalls behind a remotely executing thief.
;;;   - Disconnect-mid-steal lease expiry (`STOLEN_REMOTE -> ABORTED, gen+1`)
;;;     and monotonic `race_epoch` fences permanently reject late thief results.
;;;   - Composes directly with `merkle-kv-prefix.ss` (`H14a/H14b`) so the thief
;;;     pulls strictly missing KV suffix blocks `[start..total)`.
;;;
;;; Zero direct FFI imports (layers cleanly over `shm-slab-lane`).
;;; Grounded in `ActorBranchStealAndPrefixHandoffSafety.lean` (10/10) & CBMC (8/8).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export branch-steal-victim
        branch-steal-victim?
        spawn-branch-steal-actor!
        stop-branch-steal-actor!
        victim-park-branch!
        victim-mark-branch-dirty!
        victim-try-local-resume!
        victim-advance-race-epoch!
        victim-reclaim-expired!
        victim-slot-word-parts
        victim-local-qsbr-pins
        victim-stats
        branch-steal-teardown-fault-count
        reset-branch-steal-teardown-fault-count!
        stolen-lease-slot
        stolen-lease-branch-id
        stolen-lease-gen
        stolen-lease-race-epoch
        stolen-lease-park-kt
        stolen-lease-min-cut-pos
        stolen-lease-block-count
        stolen-lease-root32
        stolen-lease-word
        steal-branch-from-peer!
        steal-branch-with-prefix-plan!
        report-stolen-branch-result!
        cancel-peer-branch-race!
        branch-steal-pressure-suppressions)

(def +zero-root32+ (make-u8vector 32 0))

(defstruct %bs-telemetry
  ((pressure-suppressions : :fixnum))
  final: #t)

(def %bs-tel (make-%bs-telemetry 0))

(def (%bs-inc-suppression!) => :void
  (let cas ()
    (let ((cur (:- (struct-atomic-ref %bs-telemetry %bs-tel pressure-suppressions relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! %bs-telemetry %bs-tel pressure-suppressions cur (fx+ cur 1) relaxed) :fixnum) cur)
        (cas))))
  (void))

(def (branch-steal-pressure-suppressions) => :fixnum
  (:- (struct-atomic-ref %bs-telemetry %bs-tel pressure-suppressions acquire) :fixnum))

(def (%now-ns)
  (inexact->exact (floor (* (host-clock-now-s) 1e9))))

(defstruct branch-steal-victim
  ((ehost           : ensemble-actor-host)
   (actor-name      : :string)
   (table           : branch-lease-table)
   (default-lease   : :fixnum)
   (race-epoch-slot : :t)     ;; inline atomic monotonic integer (fixnum or bignum)
   (on-result       : :t)     ;; optional callback `(slot branch-id rval rdigest)`
   (thread          : :t)
   (closed-slot     : :fixnum))
  final: #t)

(def (stolen-lease-slot        (v : :vector)) => :fixnum   (:- (vector-ref v 0) :fixnum))
(def (stolen-lease-branch-id   (v : :vector))              (vector-ref v 1))
(def (stolen-lease-gen         (v : :vector)) => :fixnum   (:- (vector-ref v 2) :fixnum))
(def (stolen-lease-race-epoch  (v : :vector))              (vector-ref v 3))
(def (stolen-lease-park-kt     (v : :vector))              (vector-ref v 4))
(def (stolen-lease-min-cut-pos (v : :vector)) => :fixnum   (:- (vector-ref v 5) :fixnum))
(def (stolen-lease-block-count (v : :vector)) => :fixnum   (:- (vector-ref v 6) :fixnum))
(def (stolen-lease-root32      (v : :vector)) => :u8vector (:- (vector-ref v 7) :u8vector))
(def (stolen-lease-word        (v : :vector))              (vector-ref v 8))

;; Wait-free race-epoch read & lock-free monotonic CAS lattice updater.
;; Works identically for fixnum and bignum epochs without any raw mutex.
(def (%victim-race-epoch (v : branch-steal-victim))
  (struct-atomic-ref branch-steal-victim v race-epoch-slot acquire))

(def (%victim-advance-epoch-monotonic! (v : branch-steal-victim) cand-ep)
  (let cas ()
    (let ((cur (struct-atomic-ref branch-steal-victim v race-epoch-slot acquire)))
      (if (<= cand-ep cur)
        cur
        (if (eq? (struct-atomic-cas! branch-steal-victim v race-epoch-slot cur cand-ep acquire-release) cur)
          cand-ep
          (cas))))))

(def (%handle-steal-msg! (v : branch-steal-victim) (tbl : branch-lease-table) (msg : :vector))
  (let* ((seq  (fast-rpc-seqno msg))
         (pl   (:- (fast-rpc-payload msg) :vector))
         (slot (:- (bitwise-and (bs-frame-branch-id pl) #xffff) :fixnum))
         (verb (bs-frame-verb pl))
         (req-ep (bs-frame-race-epoch pl))
         (cur-ep (max (%victim-race-epoch v) req-ep)))
    (cond
     ((fx= verb +bs-verb-steal+)
      (let-values (((adm? madm? plvl) (mesh-residency-state)))
        (let* ((raw-lms (let ((x (bs-frame-lease-ms pl))) (if (fx> x 0) x v.default-lease)))
               (lms (mesh-residency-branch-lease-ms raw-lms adm? madm? plvl))
               (dl  (+ (%now-ns) (* lms 1000000))))
          (let-values (((rc w bid pkt mcp bc r32)
                        (branch-lease-try-steal! tbl slot cur-ep dl)))
            (if (fx= rc +bs-st-ok+)
              (let-values (((_st _d gen ep) (branch-lease-word-parts w)))
                (ensemble-host-reply-fast-rpc!
                  v.ehost msg
                  (encode-fast-rpc-steal-branch "" bid ep pkt w gen mcp bc lms
                                                +bs-verb-steal+ +bs-st-ok+ 0 r32 0
                                                seq +frpc-flag-reply+)))
              (ensemble-host-reply-fast-rpc!
                v.ehost msg
                (encode-fast-rpc-steal-branch "" slot cur-ep 0 w 0 0 0 0
                                              +bs-verb-steal+ rc 0 +zero-root32+ 0
                                              seq +frpc-flag-reply+)))))))
     ((fx= verb +bs-verb-result+)
      (let ((cg   (bs-frame-gen pl))
            (ce   (bs-frame-race-epoch pl))
            (rval (bs-frame-result-val pl))
            (rdig (bs-frame-result-digest pl))
            (vep  (%victim-race-epoch v)))
        (let-values (((rc w) (branch-lease-accept-result! tbl slot cg ce vep rval rdig)))
          (when (and (fx= rc +bs-st-ok+) (procedure? v.on-result))
            (with-catch
              (lambda (e)
                (display (string-append "[branch-steal-mesh] on-result callback fault: "
                                        (error-message e) "\n")
                         (host-console-error-port)))
              (lambda () (v.on-result slot cg rval rdig))))
          (ensemble-host-reply-fast-rpc!
            v.ehost msg
            (encode-fast-rpc-steal-branch "" slot ce 0 w cg 0 0 0
                                          +bs-verb-result+ rc rval +zero-root32+ rdig
                                          seq +frpc-flag-reply+)))))
     ((fx= verb +bs-verb-cancel+)
      ;; Cancel/reclaim path is 100% breaker-immune (`reclaim-and-shed-only`).
      (let ((rc (branch-lease-cancel-race! tbl slot req-ep)))
        (%victim-advance-epoch-monotonic! v req-ep)
        (ensemble-host-reply-fast-rpc!
          v.ehost msg
          (encode-fast-rpc-steal-branch "" slot req-ep 0 0 0 0 0 0
                                        +bs-verb-cancel+ rc 0 +zero-root32+ 0
                                        seq +frpc-flag-reply+))))
     (else
      (ensemble-host-reply-fast-rpc!
        v.ehost msg
        (encode-fast-rpc-steal-branch "" slot (%victim-race-epoch v) 0 0 0 0 0 0
                                      verb +bs-st-not-found+ 0 +zero-root32+ 0
                                      seq +frpc-flag-reply+))))))

(def (spawn-branch-steal-actor! (ehost : ensemble-actor-host)
                                actor-name: (aname : :string := "kontinuum-branch/steal")
                                n-slots: (n-slots : :fixnum := 256)
                                default-lease-ms: (lease-ms : :fixnum := 5000)
                                initial-race-epoch: (init-ep 0)
                                on-result: (on-result #f))
  => branch-steal-victim
  (let* ((tbl (open-branch-lease-table! n-slots))
         (v   (make-branch-steal-victim ehost aname tbl lease-ms
                                        init-ep on-result #f 0))
         (ah  (ensemble-host-actor-host ehost))
         (rdy (make-completion 'bs-victim-rdy))
         (th  (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (parameterize ((current-actor-host ah))
                    (ActorHost-register! ah aname)
                    (completion-try-post! rdy #t)
                    (let ((handle-msg!
                           (lambda (msg)
                             (when (and (fast-rpc-message? msg)
                                        (fx= (fast-rpc-opcode msg) +frpc-op-steal-branch+)
                                        (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                               (%handle-steal-msg! v tbl msg)))))
                      (let lp ()
                        (let ((msg (mailbox-take-deadline! #f)))
                          (unless (eq? msg 'stop)
                            (handle-msg! msg)
                            (let burst ()
                              (let ((m2 (mailbox-take-nonblocking!)))
                                (cond
                                 ((eq? m2 mailbox-empty) (lp))
                                 ((eq? m2 'stop) (void))
                                 (else
                                  (handle-msg! m2)
                                  (burst)))))))))))
                '() (list 'kont-bs-steal aname) #f)))
    (completion-wait! rdy)
    (set! (branch-steal-victim-thread v) th)
    v))

(def %branch-steal-teardown-faults (make-atomic-fxbox 0))
(def (branch-steal-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %branch-steal-teardown-faults (memory-order acquire)))
(def (reset-branch-steal-teardown-fault-count!) => :void
  (atomic-fxbox-set! %branch-steal-teardown-faults 0 (memory-order release)) (void))
(def (%branch-steal-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %branch-steal-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))

(def (stop-branch-steal-actor! (v : branch-steal-victim)) => :void
  (when (fx= (:- (struct-atomic-cas! branch-steal-victim v closed-slot 0 1 acquire-release) :fixnum) 0)
    (when v.thread
      (%branch-steal-teardown-step! (lambda () (thread-send-fast! v.thread 'stop)))
      (%branch-steal-teardown-step! (lambda () (host-thread-join! v.thread 2.0))))
    (close-branch-lease-table! v.table))
  (void))

(def (victim-park-branch! (v : branch-steal-victim) (slot : :fixnum)
                          branch-id race-epoch park-kt
                          (min-cut-pos : :fixnum) (block-count : :fixnum)
                          (root32 : :u8vector))
  (branch-lease-park! v.table slot branch-id race-epoch park-kt min-cut-pos block-count root32))

(def (victim-mark-branch-dirty! (v : branch-steal-victim) (slot : :fixnum)) => :fixnum
  (branch-lease-mark-dirty! v.table slot))

(def (victim-try-local-resume! (v : branch-steal-victim) (slot : :fixnum))
  (branch-lease-try-local-resume! v.table slot (%victim-race-epoch v)))

(def (victim-advance-race-epoch! (v : branch-steal-victim) new-epoch
                                 cancel-slots: (slots : :list := '())) => :fixnum
  (%victim-advance-epoch-monotonic! v new-epoch)
  (let lp ((xs slots) (n 0))
    (if (null? xs) n
        (let ((rc (branch-lease-cancel-race! v.table (:- (car xs) :fixnum) new-epoch)))
          (lp (cdr xs) (if (fx= rc +bs-st-ok+) (fx+ n 1) n))))))

(def (victim-reclaim-expired! (v : branch-steal-victim) (now-ns #f)) => :fixnum
  (branch-lease-reclaim-expired! v.table (or now-ns (%now-ns))))

(def (victim-slot-word-parts (v : branch-steal-victim) (slot : :fixnum))
  (branch-lease-word-parts (branch-lease-slot-word v.table slot)))

(def (victim-local-qsbr-pins (v : branch-steal-victim)) => :fixnum
  (let ((p (assq 'local-qsbr-pins (branch-lease-stats v.table))))
    (if p (:- (cdr p) :fixnum) 0)))

(def (victim-stats (v : branch-steal-victim)) => :list
  (branch-lease-stats v.table))

;; --- Thief-Side 1-RTT 96-Byte RPC Clients ---

(def (%call-steal! (ehost : ensemble-actor-host) (peer-did : :string) (aname : :string)
                   slot race-epoch gen lease-ms verb rval rdig)
  (let ((rep (ensemble-host-call-fast-rpc!
               ehost peer-did
               (lambda (sq)
                 (encode-fast-rpc-steal-branch aname slot race-epoch 0 0 gen 0 0 lease-ms
                                               verb 0 rval +zero-root32+ rdig
                                               sq +frpc-flag-req+)))))
    (unless (and (fast-rpc-message? rep)
                 (fx= (fast-rpc-opcode rep) +frpc-op-steal-branch+))
      (error "steal-branch transport failure" peer-did rep))
    (:- (fast-rpc-payload rep) :vector)))

(def (steal-branch-from-peer! (ehost : ensemble-actor-host) (peer-did : :string)
                              (slot : :fixnum)
                              actor-name: (aname : :string := "kontinuum-branch/steal")
                              min-race-epoch: (min-ep 0)
                              lease-ms: (lease-ms : :fixnum := 5000))
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (if (not (mesh-residency-branch-steal-admissible? adm? madm? plvl))
      (begin
        (%bs-inc-suppression!)
        (mesh-residency-governor-record-branch-steal-suppression!)
        (values +bs-st-not-found+ #f))
      (let* ((eff-lms (mesh-residency-branch-lease-ms lease-ms adm? madm? plvl))
             (pl (:- (%call-steal! ehost peer-did aname slot min-ep 0 eff-lms +bs-verb-steal+ 0 0) :vector))
             (st (bs-frame-status pl)))
        (if (fx= st +bs-st-ok+)
          (values st (vector slot
                             (bs-frame-branch-id pl)
                             (bs-frame-gen pl)
                             (bs-frame-race-epoch pl)
                             (bs-frame-park-kt pl)
                             (bs-frame-min-cut-pos pl)
                             (bs-frame-block-count pl)
                             (bs-frame-root32 pl)
                             (bs-frame-lease-word pl)))
          (values st #f))))))

;; Composed H15 + H14b: steal parked branch in 96 B, then compute exact missing
;; KV suffix against the thief's local `merkle-kv-index` (if `candidate-chain`
;; is supplied) or `full-missing` when thief holds none of the chain locally.
(def (steal-branch-with-prefix-plan! (ehost : ensemble-actor-host) (peer-did : :string)
                                     (slot : :fixnum) (thief-index : merkle-kv-index)
                                     (candidate-chain :? :t := #f)
                                     actor-name: (aname : :string := "kontinuum-branch/steal")
                                     min-race-epoch: (min-ep 0)
                                     lease-ms: (lease-ms : :fixnum := 5000))
  (let-values (((st lease) (steal-branch-from-peer! ehost peer-did slot actor-name: aname
                                                    min-race-epoch: min-ep lease-ms: lease-ms)))
    (if (not (fx= st +bs-st-ok+))
      (values st #f 'none 0 0)
      (let* ((lv (:- lease :vector))
             (bc (stolen-lease-block-count lv)))
        (if (and candidate-chain (fx> bc 0))
          (let-values (((pst ml) (merkle-kv-match-local thief-index (:- candidate-chain :u8vector)
                                                        count: bc)))
            (let-values (((start miss) (merkle-kv-plan-suffix bc ml)))
              (values st lv pst start miss)))
          (values st lv 'miss 0 bc))))))

(def (report-stolen-branch-result! (ehost : ensemble-actor-host) (peer-did : :string)
                                   (lease : :vector) (result-val : :fixnum) result-digest64
                                   actor-name: (aname : :string := "kontinuum-branch/steal"))
  => :fixnum
  (let ((pl (:- (%call-steal! ehost peer-did aname
                              (stolen-lease-slot lease)
                              (stolen-lease-race-epoch lease)
                              (stolen-lease-gen lease)
                              0 +bs-verb-result+ result-val result-digest64)
                :vector)))
    (bs-frame-status pl)))

(def (cancel-peer-branch-race! (ehost : ensemble-actor-host) (peer-did : :string)
                               (slot : :fixnum) fence-epoch
                               actor-name: (aname : :string := "kontinuum-branch/steal"))
  => :fixnum
  (let ((pl (:- (%call-steal! ehost peer-did aname slot fence-epoch 0 0 +bs-verb-cancel+ 0 0)
                :vector)))
    (bs-frame-status pl)))
