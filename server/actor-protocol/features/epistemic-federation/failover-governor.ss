;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/failover-governor
;;; Feature:   `(actor-protocol +epistemic-federation)` — Periodic `Bucket-3`
;;;            Split-Merkle Cut-Set Cadence Governor (`BFL-2`) & Bounded
;;;            Fail-Closed `HostUmaCrossProcessGuard.` Post-`SIGKILL` Standby
;;;            Takeover Lease Backoff Controller (`BFL-3`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS sleep (`host-thread-receive` only),
;;; NEVER bypasses `HostUmaCrossProcessGuard.`, `< 200 LOC`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-receive)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 HostUmaCrossProcessGuard.
                 host-uma-acquire-model-lease!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export
  (struct-out epistemic-bucket3-cadence-controller)
  create-bucket3-cadence-controller
  bucket3-cadence-record-token!
  bucket3-cadence-mark-cut-emitted!
  bucket3-cadence-stats
  bucket3-lease-error-static-impossible?
  epistemic-bucket3-acquire-lease-with-backoff!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct epistemic-bucket3-cadence-controller
  ((cut-interval    : :fixnum)
   (tail-limit      : :fixnum)
   (max-slab-bytes  : :fixnum)
   (tokens-since-af : AtomicFxBox)
   (dirty-bytes-af  : AtomicFxBox)
   (cuts-emitted-af : AtomicFxBox)
   (max-tail-seen-af : AtomicFxBox))
  id: tao3k/kontinuum#epistemic-bucket3-cadence-controller
  final: #t)

;; Create a Lean-validated (`BFL-2`) periodic `Bucket-3` cut-set cadence controller.
;; Fails closed (`error`) if `cut-interval = 0` or `cut-interval >= tail-limit`.
(def (create-bucket3-cadence-controller
       cut-interval:   (ci : :fixnum := qsm.+kgs4-default-cut-interval+)
       tail-limit:     (tl : :fixnum := qsm.+kgs4-tail-replay-limit+)
       max-slab-bytes: (ms : :fixnum := qsm.+kgs4-bucket3-max-payload+))
  => epistemic-bucket3-cadence-controller
  (when (fx= (qsm.bucket3-cutset-cadence-action 0 ci tl 0 ms) 2)
    (error "Fail-closed BFL-2 invalid Bucket-3 cut-set cadence (require 0 < cut_interval < tail_limit <= 256)"
           ci tl ms))
  (make-epistemic-bucket3-cadence-controller
    ci tl ms
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

;; Record one decoded token and incremental dirty state bytes; returns:
;;   - `'continue-decode` (strictly guarantees `tokens_since_cut < cut_interval < tail_limit`)
;;   - `'emit-cutset`     (caller MUST emit a new Ping-Pong Split-Merkle cut-set & call `mark-cut-emitted!`)
(def (bucket3-cadence-record-token!
       (ctrl : epistemic-bucket3-cadence-controller)
       (delta-dirty-bytes : :fixnum := 0)) => :symbol
  (using (c ctrl :- epistemic-bucket3-cadence-controller)
    (let* ((toks  (fx+ 1 (:- (atomic-fxbox-fetch-add! c.tokens-since-af 1 (memory-order acquire-release)) :fixnum)))
           (dirty (if (fx> delta-dirty-bytes 0)
                    (fx+ delta-dirty-bytes
                         (:- (atomic-fxbox-fetch-add! c.dirty-bytes-af delta-dirty-bytes (memory-order acquire-release)) :fixnum))
                    (:- (atomic-fxbox-ref c.dirty-bytes-af (memory-order acquire)) :fixnum)))
           (prev-mx (:- (atomic-fxbox-ref c.max-tail-seen-af (memory-order acquire)) :fixnum)))
      (when (fx> toks prev-mx)
        (atomic-fxbox-set! c.max-tail-seen-af toks (memory-order release)))
      (let ((act (qsm.bucket3-cutset-cadence-action toks c.cut-interval c.tail-limit dirty c.max-slab-bytes)))
        (cond ((fx= act 0) 'continue-decode)
              ((fx= act 1) 'emit-cutset)
              (else        'reject-invalid-cadence))))))

(def (bucket3-cadence-mark-cut-emitted!
       (ctrl : epistemic-bucket3-cadence-controller)) => :fixnum
  (using (c ctrl :- epistemic-bucket3-cadence-controller)
    (atomic-fxbox-set! c.tokens-since-af 0 (memory-order release))
    (atomic-fxbox-set! c.dirty-bytes-af 0 (memory-order release))
    (fx+ 1 (:- (atomic-fxbox-fetch-add! c.cuts-emitted-af 1 (memory-order acquire-release)) :fixnum))))

(def (bucket3-cadence-stats (ctrl : epistemic-bucket3-cadence-controller)) => :list
  (using (c ctrl :- epistemic-bucket3-cadence-controller)
    `((cut-interval      . ,c.cut-interval)
      (tail-limit        . ,c.tail-limit)
      (tokens-since-cut  . ,(atomic-fxbox-ref c.tokens-since-af (memory-order acquire)))
      (dirty-bytes       . ,(atomic-fxbox-ref c.dirty-bytes-af (memory-order acquire)))
      (cuts-emitted      . ,(atomic-fxbox-ref c.cuts-emitted-af (memory-order acquire)))
      (max-tail-observed . ,(atomic-fxbox-ref c.max-tail-seen-af (memory-order acquire))))))

(def (%string-contains-sub? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (fx<= nl 0) (fx< hl nl))
      #f
      (let lp ((i 0))
        (if (fx> (fx+ i nl) hl)
          #f
          (if (string=? (substring hay i (fx+ i nl)) needle)
            #t
            (lp (fx+ i 1))))))))

;; Classify whether a `HostUmaCrossProcessGuard.` admission exception denotes a
;; static physical impossibility (never retry) vs transient post-`SIGKILL` reclaim.
(def (bucket3-lease-error-static-impossible? err) => :boolean
  (let ((txt (cond
               ((string? err) err)
               ((symbol? err) (symbol->string err))
               (else (call-with-output-string (lambda (p) (display-exception err p)))))))
    (or (%string-contains-sub? txt "reject-model-exceeds-host-uma-cap")
        (%string-contains-sub? txt "reject-invalid-request-or-ram")
        (%string-contains-sub? txt "reject-static"))))

;; Fail-closed bounded exponential backoff wrapper around `HostUmaCrossProcessGuard.`
;; (`host-uma-acquire-model-lease!`) for post-`SIGKILL` standby takeover (`BFL-3`).
;; NEVER bypasses `HostUmaCrossProcessGuard.`. Parks zero-CPU via `host-thread-receive`.
;; Returns `(values ok? handle-or-error attempts-used total-wait-ms)`.
(def (epistemic-bucket3-acquire-lease-with-backoff!
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       max-attempts:            (max-att : :fixnum := qsm.+kgs4-default-lease-max-retries+)
       base-backoff-ms:         (base-ms : :fixnum := 250)
       cap-backoff-ms:          (cap-ms  : :fixnum := 2000)
       per-expert-sliced-gpu?:  (sliced? : :boolean := #f)
       pre-wired-elastic?:      (elastic? : :boolean := #f)
       policy:                  (policy : :t := HostUmaCrossProcessGuard.)
       acquire-fn:              (acq-fn : :t := #f)
       wait-fn:                 (w-fn   : :t := #f))
  (let ((do-acq  (if (procedure? acq-fn)
                   acq-fn
                   (lambda ()
                     (host-uma-acquire-model-lease!
                       gguf-path max-seq-len
                       wait-timeout-s: 0.0
                       per-expert-sliced-gpu?: sliced?
                       pre-wired-elastic?: elastic?
                       policy: policy))))
        (do-wait (if (procedure? w-fn)
                   w-fn
                   (lambda (ms)
                     (host-thread-receive (fl/ (exact->inexact ms) 1000.0) 'b3-uma-backoff)))))
    (let lp ((att 0) (waited-ms 0))
      (let-values (((ok? res)
                    (with-catch
                      (lambda (e) (values #f e))
                      (lambda () (values #t (do-acq))))))
        (if ok?
          (values #t res (fx+ att 1) waited-ms)
          (let* ((static? (bucket3-lease-error-static-impossible? res))
                 (act     (qsm.bucket3-takeover-lease-retry-action
                            att (fxmax 0 (fx- max-att 1)) #t static? base-ms cap-ms)))
            (if (fx< act 2)
              (values #f res (fx+ att 1) waited-ms)
              (let ((wait-ms (fxquotient (fx- act 2) 2)))
                (do-wait wait-ms)
                (lp (fx+ att 1) (fx+ waited-ms wait-ms))))))))))
