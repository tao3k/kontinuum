;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Zero-Stoppage SRFI-226 Continuation Trap Syscall Table, QSBR Pin
;;; Detach/Reattach Lifecycle & ADR-0094 GDN Latent-Grafting Orchestrator
;;; (`server/delta-strata/trap-syscall.ss`, ADR-0122 / REQ-TRAP-1..5).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO edits to `server/delimited-control/`.
;;; Bridges:
;;;   1. `server/continuation-plane/effect-handlers.ss`: real SRFI-226 `effect-continuation` with
;;;      60-bit inline atomic header CAS (`resume-effect-k!`, `abort-effect-k!`,
;;;      `invalidate-effect-k!`, `park-effect-k!`, `detach-effect-k-epoch-pin!`,
;;;      `reattach-effect-k-epoch-pin!`, `with-continuation-registry`).
;;;   2. `runtime/residency/latent-thought-graft-bridge.ss`: double-sealed `KLTC` v1
;;;      binary IEEE-754 capsules (`0` JSON bytes, `0` reprefill tokens) and
;;;      cross-model rank-`r` low-rank latent projector (`d_src -> d_dst`).
;;;   3. `runtime/wave-compiler/gdn-chunk-wave-compiler.ss` (`ADR-0094`): evaluates
;;;      against immutable `S_0` (`0` COW bytes), commits `0` (`0-ULP`) on tool
;;;      exception / tamper `422` / tenant `403` / expiry `409` / `commit?: #f`,
;;;      and commits `k in [1, T]` atomically strictly after verified resumption.
;;;   4. Composable IoC HTTP routes:
;;;      `GET /v1/traps/telemetry`, `POST /v1/traps/tax-savings`, `POST /v1/traps/reap`.

(import (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export +emmu-effect-trap-suspend+
        +emmu-effect-graft-latent+
        +trap-pin-detach-threshold-ms+
        (struct-out trap-slot)
        (struct-out trap-syscall-table)
        make-empty-trap-syscall-table
        trap-table-telemetry
        trap-advance-tick!
        trap-detach-epoch-pin!
        trap-invalidate!
        trap-abort!
        trap-table-reap-expired!
        make-trap-suspend-effect-handler
        make-latent-graft-effect-handler
        trap-run-or-suspend!
        trap-resume-with-capsule!
        execute-trapped-latent-handoff-gdn!
        dispatch-trap-syscall-route)

(def +emmu-effect-trap-suspend+      'emmu/trap-syscall-suspend)
(def +emmu-effect-graft-latent+      'emmu/graft-latent-capsule)
(def +trap-pin-detach-threshold-ms+  10)

(defstruct trap-slot
  (trap-id
   ek
   state            ;; 'suspended | 'resuming | 'resumed | 'aborted | 'expired
   pin-mode         ;; 'pinned | 'watch-only | 'none
   domain-tag
   policy-seal
   src-model
   dst-model
   epoch
   deadline-tick
   expected-wait-ms
   tool-name
   resume-count)
  transparent: #t)

(defstruct trap-syscall-table
  (mtx
   reg
   slots
   next-id
   now-tick
   issued
   active
   resumed
   aborted
   expired
   pinned
   watch-only
   replay-rejects
   seal-rejects
   tamper-rejects
   shape-rejects
   json-bytes-emitted
   reprefill-tokens)
  transparent: #t)

(def (make-empty-trap-syscall-table initial-tick: (t0 1))
  (make-trap-syscall-table
    (make-completion-fifo-gate 'trap-syscall-table)
    (make-parked-continuation-registry)
    (make-hash-table)
    1
    t0
    0 0 0 0 0 0 0
    0 0 0 0
    0 0))

(def (%with-trap-lock (tbl : trap-syscall-table) (thunk : :procedure))
  (with-completion-fifo-gate (trap-syscall-table-mtx tbl) (thunk)))

;; Must be called with `tbl.mtx` held. Transitions slot out of active/pin accounting.
(def (%settle-slot-locked! (tbl : trap-syscall-table) (sl : trap-slot) (terminal : :symbol))
  (let ((pm (trap-slot-pin-mode sl)))
    (set! (trap-slot-state sl) terminal)
    (set! (trap-slot-pin-mode sl) 'none)
    (set! (trap-syscall-table-active tbl) (fx- (trap-syscall-table-active tbl) 1))
    (cond
     ((eq? pm 'pinned)
      (set! (trap-syscall-table-pinned tbl) (fx- (trap-syscall-table-pinned tbl) 1)))
     ((eq? pm 'watch-only)
      (set! (trap-syscall-table-watch-only tbl) (fx- (trap-syscall-table-watch-only tbl) 1))))
    (cond
     ((eq? terminal 'resumed)
      (set! (trap-slot-resume-count sl) (fx+ (trap-slot-resume-count sl) 1))
      (set! (trap-syscall-table-resumed tbl) (fx+ (trap-syscall-table-resumed tbl) 1)))
     ((eq? terminal 'aborted)
      (set! (trap-syscall-table-aborted tbl) (fx+ (trap-syscall-table-aborted tbl) 1)))
     ((eq? terminal 'expired)
      (set! (trap-syscall-table-expired tbl) (fx+ (trap-syscall-table-expired tbl) 1))))))

(def (%bump-reject-locked! (tbl : trap-syscall-table) (code : :fixnum))
  (cond
   ((fx= code 409)
    (set! (trap-syscall-table-replay-rejects tbl) (fx+ (trap-syscall-table-replay-rejects tbl) 1)))
   ((fx= code 403)
    (set! (trap-syscall-table-seal-rejects tbl) (fx+ (trap-syscall-table-seal-rejects tbl) 1)))
   ((fx= code 422)
    (set! (trap-syscall-table-tamper-rejects tbl) (fx+ (trap-syscall-table-tamper-rejects tbl) 1)))
   ((fx= code 400)
    (set! (trap-syscall-table-shape-rejects tbl) (fx+ (trap-syscall-table-shape-rejects tbl) 1)))))

(def (trap-table-telemetry (tbl : trap-syscall-table))
  (%with-trap-lock tbl
    (lambda ()
      (let* ((reg (trap-syscall-table-reg tbl))
             (iss (trap-syscall-table-issued tbl))
             (act (trap-syscall-table-active tbl))
             (res (trap-syscall-table-resumed tbl))
             (abr (trap-syscall-table-aborted tbl))
             (exp (trap-syscall-table-expired tbl))
             (pin (trap-syscall-table-pinned tbl))
             (wo  (trap-syscall-table-watch-only tbl))
             (reg-live (registry-live-count reg))
             (reg-pin  (registry-pinned-count reg))
             (reg-wo   (registry-watch-only-count reg)))
        (hash ("now_tick"             (trap-syscall-table-now-tick tbl))
              ("issued_traps"         iss)
              ("active_traps"         act)
              ("resumed_traps"        res)
              ("aborted_traps"        abr)
              ("expired_traps"        exp)
              ("pinned_traps"         pin)
              ("watch_only_traps"     wo)
              ("conserved"            (and (fx= (fx+ act (fx+ res (fx+ abr exp))) iss)
                                           (fx= (fx+ pin wo) act)))
              ("registry_live_k"      reg-live)
              ("registry_pinned_k"    reg-pin)
              ("registry_watch_only_k" reg-wo)
              ("leaked_k"             (fx- reg-live act))
              ("replay_rejects"       (trap-syscall-table-replay-rejects tbl))
              ("seal_rejects"         (trap-syscall-table-seal-rejects tbl))
              ("tamper_rejects"       (trap-syscall-table-tamper-rejects tbl))
              ("shape_rejects"        (trap-syscall-table-shape-rejects tbl))
              ("json_bytes_emitted"   (trap-syscall-table-json-bytes-emitted tbl))
              ("reprefill_tokens"     (trap-syscall-table-reprefill-tokens tbl)))))))

(def (trap-advance-tick! (tbl : trap-syscall-table) (delta : :fixnum)) => :fixnum
  (%with-trap-lock tbl
    (lambda ()
      (when (fx> delta 0)
        (set! (trap-syscall-table-now-tick tbl)
              (fx+ (trap-syscall-table-now-tick tbl) delta)))
      (trap-syscall-table-now-tick tbl))))

;; Explicitly transition a suspended trap's 44-bit QSBR epoch pin `PINNED -> WATCH-ONLY`
;; so long-wait external I/O stops blocking MoE slab reclamation (`REQ-TRAP-1`).
(def (trap-detach-epoch-pin! (tbl : trap-syscall-table) (trap-id : :integer))
  (let ((ek-or-err
          (%with-trap-lock tbl
            (lambda ()
              (let ((sl (hash-get (trap-syscall-table-slots tbl) trap-id)))
                (cond
                 ((not sl) '(err 404 "trap-not-found"))
                 ((not (eq? (trap-slot-state sl) 'suspended))
                  '(err 409 "trap-not-suspended"))
                 ((eq? (trap-slot-pin-mode sl) 'watch-only)
                  '(already))
                 (else
                  (let ((ok? (detach-effect-k-epoch-pin! (trap-slot-ek sl))))
                    (if ok?
                      (begin
                        (set! (trap-slot-pin-mode sl) 'watch-only)
                        (set! (trap-syscall-table-pinned tbl)
                              (fx- (trap-syscall-table-pinned tbl) 1))
                        (set! (trap-syscall-table-watch-only tbl)
                              (fx+ (trap-syscall-table-watch-only tbl) 1))
                        '(ok))
                      '(err 409 "detach-pin-failed"))))))))))
    (cond
     ((eq? (car ek-or-err) 'ok)
      (values #t 200 (hash ("trap_id" trap-id) ("pin_mode" 'watch-only) ("detached" #t))))
     ((eq? (car ek-or-err) 'already)
      (values #t 200 (hash ("trap_id" trap-id) ("pin_mode" 'watch-only) ("detached" #f))))
     (else
      (values #f (cadr ek-or-err) (hash ("error" (caddr ek-or-err)) ("trap_id" trap-id)))))))

;; Lock-free 60-bit header invalidation (`dirty=1, gen+1`) on a suspended trap.
(def (trap-invalidate! (tbl : trap-syscall-table) (trap-id : :integer))
  (let ((ek (%with-trap-lock tbl
              (lambda ()
                (let ((sl (hash-get (trap-syscall-table-slots tbl) trap-id)))
                  (and sl (eq? (trap-slot-state sl) 'suspended) (trap-slot-ek sl)))))))
    (if (not ek)
      (values #f 409 (hash ("error" "trap-not-suspended") ("trap_id" trap-id)))
      (let ((ok? (invalidate-effect-k! ek)))
        (values ok? (if ok? 200 409) (hash ("trap_id" trap-id) ("invalidated" ok?)))))))

;; Explicitly abort a suspended trap and release its pinned SRFI-226 continuation (`0` leaks).
(def (trap-abort! (tbl : trap-syscall-table) (trap-id : :integer))
  (let ((ek (%with-trap-lock tbl
              (lambda ()
                (let ((sl (hash-get (trap-syscall-table-slots tbl) trap-id)))
                  (if (and sl (eq? (trap-slot-state sl) 'suspended))
                    (begin
                      (%settle-slot-locked! tbl sl 'aborted)
                      (trap-slot-ek sl))
                    #f))))))
    (if (not ek)
      (values #f 409 (hash ("error" "trap-not-suspended-or-missing") ("trap_id" trap-id)))
      (begin
        (abort-effect-k! ek)
        (values #t 200 (hash ("trap_id" trap-id) ("state" 'aborted) ("committed_len" 0)))))))

;; Deterministic TTL reaper: expires every `SUSPENDED` trap with `now_tick >= deadline_tick`
;; and aborts its continuation outside the table mutex (`leaked_k == 0`).
(def (trap-table-reap-expired! (tbl : trap-syscall-table) now-tick: (override-tick #f))
  (let ((victims
          (%with-trap-lock tbl
            (lambda ()
              (when (and (fixnum? override-tick)
                         (fx> override-tick (trap-syscall-table-now-tick tbl)))
                (set! (trap-syscall-table-now-tick tbl) override-tick))
              (let ((cur (trap-syscall-table-now-tick tbl))
                    (acc '()))
                (hash-for-each
                  (lambda (_tid sl)
                    (when (and (eq? (trap-slot-state sl) 'suspended)
                               (>= cur (trap-slot-deadline-tick sl)))
                      (%settle-slot-locked! tbl sl 'expired)
                      (set! acc (cons (cons (trap-slot-trap-id sl) (trap-slot-ek sl)) acc))))
                  (trap-syscall-table-slots tbl))
                acc)))))
    (for-each (lambda (p) (abort-effect-k! (cdr p))) victims)
    (let ((ids (map car victims)))
      (hash ("reaped_count" (length ids))
            ("reaped_ids"   ids)
            ("now_tick"     (trap-syscall-table-now-tick tbl))))))

;; SRFI-226 algebraic effect handler for `'emmu/trap-syscall-suspend`.
;; Payload hash keys (optional defaults): `"tool"`, `"ttl_ticks"` (10), `"expected_wait_ms"` (1), `"request"`.
;; Parks `ek` in-place (auto-detaching QSBR epoch pin when `expected_wait_ms > 10`) and
;; yields a suspended receipt WITHOUT tearing down the model's continuation frame!
(def (make-trap-suspend-effect-handler (tbl : trap-syscall-table)
                                       domain-tag
                                       (policy-seal : :string)
                                       (src-model : :string)
                                       (dst-model : :string))
  (cons +emmu-effect-trap-suspend+
        (lambda (payload ek)
          (let* ((ht       (if (hash-table? payload) payload (hash ("request" payload))))
                 (tool-nm  (or (hash-get ht "tool") "latent-tool"))
                 (ttl      (let ((v (hash-get ht "ttl_ticks")))
                             (if (and (fixnum? v) (fx> v 0)) v 10)))
                 (wait-ms  (let ((v (hash-get ht "expected_wait_ms")))
                             (if (and (fixnum? v) (fx>= v 0)) v 1)))
                 (req-data (hash-get ht "request"))
                 (reg      (trap-syscall-table-reg tbl))
                 (ep       (effect-continuation-epoch ek)))
            ;; Avoid double-parking when `with-continuation-registry` already parked `ek`!
            (unless (eq? (current-continuation-registry) reg)
              (park-effect-k! reg ek #f))
            (let* ((want-detach? (fx> wait-ms +trap-pin-detach-threshold-ms+))
                   (detached?    (and want-detach? (detach-effect-k-epoch-pin! ek)))
                   (pmode        (if detached? 'watch-only 'pinned))
                   (res-info
                     (%with-trap-lock tbl
                       (lambda ()
                         (let* ((tid (trap-syscall-table-next-id tbl))
                                (now (trap-syscall-table-now-tick tbl))
                                (dl  (+ now ttl))
                                (sl  (make-trap-slot
                                       tid ek 'suspended pmode
                                       domain-tag policy-seal src-model dst-model
                                       ep dl wait-ms tool-nm 0)))
                           (set! (trap-syscall-table-next-id tbl) (+ tid 1))
                           (hash-put! (trap-syscall-table-slots tbl) tid sl)
                           (set! (trap-syscall-table-issued tbl)
                                 (fx+ (trap-syscall-table-issued tbl) 1))
                           (set! (trap-syscall-table-active tbl)
                                 (fx+ (trap-syscall-table-active tbl) 1))
                           (if (eq? pmode 'watch-only)
                             (set! (trap-syscall-table-watch-only tbl)
                                   (fx+ (trap-syscall-table-watch-only tbl) 1))
                             (set! (trap-syscall-table-pinned tbl)
                                   (fx+ (trap-syscall-table-pinned tbl) 1)))
                           (cons tid dl))))))
              (hash ("status"             'trapped)
                    ("trap_id"            (car res-info))
                    ("pin_mode"           pmode)
                    ("epoch"              ep)
                    ("deadline_tick"      (cdr res-info))
                    ("expected_wait_ms"   wait-ms)
                    ("tool"               tool-nm)
                    ("request"            req-data)
                    ("slot_evicted"       #f)
                    ("json_bytes_emitted" 0)
                    ("reprefill_tokens"   0)))))))

;; Koka-style zero-capture tail-resumptive handler for `'emmu/graft-latent-capsule` (`ADR-0129`).
(def (make-latent-graft-effect-handler (adp : latent-graft-adapter)
                                       req-domain
                                       (req-policy-seal : :string)
                                       alpha: (alpha 1.0)
                                       max-norm: (max-norm 100.0)
                                       norm-mode: (norm-mode 'clamp))
  (cons +emmu-effect-graft-latent+
        (make-tail-effect-handler
          (lambda (payload)
            (let* ((cap-bv (hash-get payload "capsule_u8"))
                   (h-base (hash-get payload "h_base"))
                   (h-out  (hash-get payload "h_out")))
              (let-values (((uok ucode cap-or-err)
                            (unpack-latent-capsule-u8
                              cap-bv
                              (latent-graft-adapter-domain-tag adp)
                              (latent-graft-adapter-src-model adp)
                              (latent-graft-adapter-dst-model adp)
                              (latent-graft-adapter-policy-seal adp))))
                (if (not uok)
                  (hash ("ok" #f) ("status" ucode) ("error" cap-or-err))
                  (let-values (((pok pcode prep)
                                (project-and-graft-latent-batch!
                                  adp cap-or-err h-base h-out req-domain req-policy-seal
                                  alpha: alpha max-norm: max-norm norm-mode: norm-mode)))
                    (hash ("ok" pok) ("status" pcode) ("report" prep))))))))))

;; Execute a model continuation thunk inside a pinned 44-bit QSBR epoch and the
;; trap table's `continuation-registry`. If `thunk` invokes `'emmu/trap-syscall-suspend`,
;; control yields immediately with `status = 'trapped` while `ek` stays live in-place!
(def (trap-run-or-suspend! (tbl : trap-syscall-table)
                           domain-tag
                           (policy-seal : :string)
                           (src-model : :string)
                           (dst-model : :string)
                           (thunk : :procedure)
                           epoch: (ep 1)
                           extra-handlers: (extra '()))
  (with-continuation-epoch ep
    (lambda ()
      (with-continuation-registry (trap-syscall-table-reg tbl)
        (lambda ()
          (with-oopp-effect-policy
            (cons (make-trap-suspend-effect-handler tbl domain-tag policy-seal src-model dst-model)
                  extra)
            thunk))))))

;; Linear one-shot in-place resumption with a double-sealed `KLTC` v1 binary capsule
;; projected via `adp` into `h-out-f32`. Two-layer protection: mutex FSM claim +
;; 60-bit atomic `effect-continuation` header CAS (`resume-effect-k!`).
;; Non-owner `400`/`403`/`422` rejections leave the trap alive (anti-DoS) unless
;; `abort-on-error?: #t` is requested by the owner.
(def (trap-resume-with-capsule! (tbl : trap-syscall-table)
                                (trap-id : :integer)
                                (adp : latent-graft-adapter)
                                capsule-u8
                                (h-base-f32 : :f32vector)
                                (h-out-f32 : :f32vector)
                                req-domain
                                (req-policy-seal : :string)
                                alpha: (alpha 1.0)
                                rms-eps: (rms-eps 1.0e-5)
                                rms-norm?: (rms-norm? #t)
                                max-norm: (max-norm 100.0)
                                norm-mode: (norm-mode 'clamp)
                                fresh-epoch: (fresh-ep -1)
                                abort-on-error?: (abort-on-err? #f))
  ;; Step 1: Peek slot identity, expiry & settle status atomically under mutex.
  (let ((peek
          (%with-trap-lock tbl
            (lambda ()
              (let ((sl (hash-get (trap-syscall-table-slots tbl) trap-id)))
                (cond
                 ((not sl) '(fail 404 "trap-not-found" #f))
                 ((not (eq? (trap-slot-state sl) 'suspended))
                  (%bump-reject-locked! tbl 409)
                  '(fail 409 "trap-already-settled" #f))
                 ((>= (trap-syscall-table-now-tick tbl) (trap-slot-deadline-tick sl))
                  (%settle-slot-locked! tbl sl 'expired)
                  (%bump-reject-locked! tbl 409)
                  (list 'fail 409 "trap-expired" (trap-slot-ek sl)))
                 ((effect-continuation-dirty? (trap-slot-ek sl))
                  (%settle-slot-locked! tbl sl 'aborted)
                  (%bump-reject-locked! tbl 409)
                  (list 'dirty 409 "trap-invalidated" (trap-slot-ek sl)))
                 (else
                  (list 'live
                        (trap-slot-domain-tag sl)
                        (trap-slot-policy-seal sl)
                        (trap-slot-src-model sl)
                        (trap-slot-dst-model sl)))))))))
    (cond
     ((eq? (car peek) 'fail)
      (when (cadddr peek) (abort-effect-k! (cadddr peek)))
      (values #f (cadr peek) (hash ("error" (caddr peek)) ("trap_id" trap-id) ("resumed" #f))))
     ((eq? (car peek) 'dirty)
      (let ((ek (cadddr peek)))
        (resume-effect-k! ek #f) ;; records `stale_resume_rejected` via 60-bit CAS
        (abort-effect-k! ek))
      (values #f 409 (hash ("error" "trap-invalidated") ("trap_id" trap-id) ("resumed" #f))))
     (else
      (let ((exp-dom (list-ref peek 1))
            (exp-pol (list-ref peek 2))
            (exp-sm  (list-ref peek 3))
            (exp-dm  (list-ref peek 4)))
        ;; Step 2: Double-verify binary `KLTC` v1 capsule + 64-bit seal BEFORE claiming `ek`.
        (let-values (((uok ucode cap-or-err)
                      (unpack-latent-capsule-u8 capsule-u8 exp-dom exp-sm exp-dm exp-pol)))
          (if (not uok)
            (begin
              (%with-trap-lock tbl (lambda () (%bump-reject-locked! tbl ucode)))
              (when abort-on-err? (trap-abort! tbl trap-id))
              (let ((e (hash-copy cap-or-err)))
                (hash-put! e "trap_id" trap-id)
                (hash-put! e "resumed" #f)
                (values #f ucode e)))
            ;; Step 3: Verify request matches trap seal + atomic low-rank projection.
            (let-values (((pok pcode prep)
                          (if (or (not (= req-domain exp-dom))
                                  (not (string=? req-policy-seal exp-pol)))
                            (values #f 403 (hash ("error" "request-trap-seal-mismatch")
                                                 ("u32_domain_collided"
                                                  (and (not (= req-domain exp-dom))
                                                       (= (bitwise-and req-domain #xFFFFFFFF)
                                                          (bitwise-and exp-dom #xFFFFFFFF))))
                                                 ("mutated" #f)))
                            (project-and-graft-latent-batch!
                              adp cap-or-err h-base-f32 h-out-f32 req-domain req-policy-seal
                              alpha: alpha rms-eps: rms-eps rms-norm?: rms-norm?
                              max-norm: max-norm norm-mode: norm-mode))))
              (if (not pok)
                (begin
                  (%with-trap-lock tbl (lambda () (%bump-reject-locked! tbl pcode)))
                  (when abort-on-err? (trap-abort! tbl trap-id))
                  (let ((e (hash-copy prep)))
                    (hash-put! e "trap_id" trap-id)
                    (hash-put! e "resumed" #f)
                    (values #f pcode e)))
                ;; Step 4: Atomically claim `'suspended -> 'resuming` under mutex (Actor-Fanout race gate!).
                (let ((claim
                        (%with-trap-lock tbl
                          (lambda ()
                            (let ((sl (hash-get (trap-syscall-table-slots tbl) trap-id)))
                              (cond
                               ((or (not sl) (not (eq? (trap-slot-state sl) 'suspended)))
                                (%bump-reject-locked! tbl 409)
                                '(lost 409 "trap-already-settled" #f))
                               ((>= (trap-syscall-table-now-tick tbl) (trap-slot-deadline-tick sl))
                                (%settle-slot-locked! tbl sl 'expired)
                                (%bump-reject-locked! tbl 409)
                                (list 'lost 409 "trap-expired" (trap-slot-ek sl)))
                               (else
                                (set! (trap-slot-state sl) 'resuming)
                                (list 'won sl (trap-slot-ek sl)
                                      (eq? (trap-slot-pin-mode sl) 'watch-only)))))))))
                  (if (eq? (car claim) 'lost)
                    (begin
                      (when (cadddr claim) (abort-effect-k! (cadddr claim)))
                      (values #f 409 (hash ("error" (caddr claim)) ("trap_id" trap-id) ("resumed" #f))))
                    ;; Step 5: Outside mutex, reattach QSBR pin if WATCH-ONLY, then invoke 60-bit CAS `resume-effect-k!`.
                    (let* ((sl         (list-ref claim 1))
                           (ek         (list-ref claim 2))
                           (was-watch? (list-ref claim 3))
                           (reatt?     (and was-watch? (reattach-effect-k-epoch-pin! ek fresh-ep)))
                           (val        (hash ("trap_id"            trap-id)
                                             ("h_grafted"          h-out-f32)
                                             ("graft_report"       prep)
                                             ("reattached_pin"     reatt?)
                                             ("json_bytes_emitted" 0)
                                             ("reprefill_tokens"   0)))
                           (exn-box    (box #f))
                           (k-res      (with-catch
                                         (lambda (e) (set-box! exn-box e) '%trap-resume-exn)
                                         (lambda () (resume-effect-k! ek val)))))
                      (cond
                       ((or (eq? k-res 'invalidated) (eq? k-res 'already-settled))
                        (abort-effect-k! ek)
                        (%with-trap-lock tbl
                          (lambda ()
                            (%settle-slot-locked! tbl sl 'aborted)
                            (%bump-reject-locked! tbl 409)))
                        (values #f 409
                                (hash ("error" (if (eq? k-res 'invalidated)
                                                 "trap-invalidated"
                                                 "trap-already-settled"))
                                      ("trap_id" trap-id)
                                      ("resumed" #f))))
                       ((eq? k-res '%trap-resume-exn)
                        (%with-trap-lock tbl
                          (lambda () (%settle-slot-locked! tbl sl 'aborted)))
                        (values #f 500
                                (hash ("error" "resumed-continuation-raised")
                                      ("trap_id" trap-id)
                                      ("resumed" #f))))
                       (else
                        (%with-trap-lock tbl
                          (lambda () (%settle-slot-locked! tbl sl 'resumed)))
                        (values #t 200
                                (hash ("trap_id"            trap-id)
                                      ("resumed"            #t)
                                      ("reattached_pin"     reatt?)
                                      ("result"             k-res)
                                      ("graft_report"       prep)
                                      ("json_bytes_emitted" 0)
                                      ("reprefill_tokens"   0)))))))))))))))))

;; Closed-loop `ADR-0094` GDN execution around a zero-stoppage trap & latent graft:
;;   1. Read-only NEON `execute-gdn-wy-eval-fanout!` against immutable `S_0` (`0` COW bytes).
;;   2. Run `model-a-thunk` -> traps in-place via `'emmu/trap-syscall-suspend`.
;;   3. Run `coprocessor-fn` (tool or co-resident Model B) returning a `KLTC` v1 capsule `u8vector`.
;;      On exception -> abort `ek` (`leaked_k=0`) and commit `0` (`0-ULP` untouched `S_0`!).
;;   4. Resume Model A in-place via `trap-resume-with-capsule!` (`abort-on-error?: #t`).
;;      On any `400`/`403`/`409`/`422`/`500` -> commit `0` (`0-ULP` untouched `S_0`!).
;;   5. On verified resumption + `commit?: #t` -> single-sweep `execute-gdn-wy-commit-prefix-fanout!`.
(def (execute-trapped-latent-handoff-gdn!
       (tbl : trap-syscall-table)
       (gdn-plan : gdn-chunk-wave-plan)
       (gdn-s : :f32vector) (gdn-q : :f32vector) (gdn-k : :f32vector)
       (gdn-v : :f32vector) (gdn-alpha : :f32vector) (gdn-beta : :f32vector)
       (gdn-delta : :f32vector) (gdn-out : :f32vector)
       (proposed-commit : :fixnum)
       (adp : latent-graft-adapter)
       (h-base-f32 : :f32vector)
       (h-out-f32 : :f32vector)
       (slab-pool : worker-slab-pool)
       req-domain (req-policy-seal : :string)
       (model-a-thunk : :procedure)
       (coprocessor-fn : :procedure)
       alpha: (alpha 1.0)
       max-norm: (max-norm 100.0)
       norm-mode: (norm-mode 'clamp)
       epoch: (ep 1)
       commit?: (commit? #t))
  (let ((T (gdn-chunk-wave-plan-chunk-len gdn-plan)))
    (if (or (fx< proposed-commit 0) (fx> proposed-commit T))
      (values #f 400 (hash ("error" "invalid-proposed-commit")
                           ("committed_len" 0) ("gdn_mutated" #f) ("cow_copy_bytes" 0)))
      (begin
        ;; Step 1: Read-only NEON GDN evaluation against immutable S_0
        (execute-gdn-wy-eval-fanout!
          gdn-plan gdn-s gdn-q gdn-k gdn-v gdn-alpha gdn-beta gdn-delta gdn-out slab-pool)
        ;; Step 2: Run Model A until it yields a live SRFI-226 trap
        (let ((trap-rec
                (trap-run-or-suspend!
                  tbl
                  (latent-graft-adapter-domain-tag adp)
                  (latent-graft-adapter-policy-seal adp)
                  (latent-graft-adapter-src-model adp)
                  (latent-graft-adapter-dst-model adp)
                  model-a-thunk
                  epoch: ep)))
          (if (not (and (hash-table? trap-rec) (eq? (hash-get trap-rec "status") 'trapped)))
            (values #f 422 (hash ("error" "model-did-not-trap")
                                 ("committed_len" 0) ("gdn_mutated" #f) ("cow_copy_bytes" 0)))
            (let* ((tid     (hash-get trap-rec "trap_id"))
                   (pin-m   (hash-get trap-rec "pin_mode"))
                   (tool-ex (box #f))
                   (cap-bv  (with-catch
                              (lambda (e) (set-box! tool-ex e) #f)
                              (lambda () (coprocessor-fn trap-rec gdn-out)))))
              (if (unbox tool-ex)
                (begin
                  (trap-abort! tbl tid)
                  (values #f 502 (hash ("error"              "coprocessor-tool-exception")
                                       ("trap_id"            tid)
                                       ("committed_len"      0)
                                       ("gdn_mutated"        #f)
                                       ("cow_copy_bytes"     0)
                                       ("json_bytes_emitted" 0)
                                       ("reprefill_tokens"   0))))
                (let-values (((rok rcode rrep)
                              (trap-resume-with-capsule!
                                tbl tid adp cap-bv h-base-f32 h-out-f32
                                req-domain req-policy-seal
                                alpha: alpha max-norm: max-norm norm-mode: norm-mode
                                fresh-epoch: (fx+ ep 1)
                                abort-on-error?: #t)))
                  (if (not rok)
                    (let ((err (hash-copy rrep)))
                      (hash-put! err "committed_len" 0)
                      (hash-put! err "gdn_mutated" #f)
                      (hash-put! err "cow_copy_bytes" 0)
                      (values #f rcode err))
                    (let ((eff (if commit? proposed-commit 0)))
                      (when (fx> eff 0)
                        (execute-gdn-wy-commit-prefix-fanout!
                          gdn-plan gdn-s gdn-k gdn-delta gdn-alpha eff slab-pool))
                      (values #t 200
                              (hash ("status"             (if commit? 'committed 'readonly-aborted))
                                    ("trap_id"            tid)
                                    ("initial_pin_mode"   pin-m)
                                    ("reattached_pin"     (hash-get rrep "reattached_pin"))
                                    ("result"             (hash-get rrep "result"))
                                    ("graft_report"       (hash-get rrep "graft_report"))
                                    ("proposed_commit"    proposed-commit)
                                    ("committed_len"      eff)
                                    ("gdn_mutated"        (fx> eff 0))
                                    ("cow_copy_bytes"     0)
                                    ("json_bytes_emitted" 0)
                                    ("reprefill_tokens"   0))))))))))))))

(def (%trap-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable IoC HTTP route dispatcher:
;;   - `GET  /v1/traps/telemetry`
;;   - `POST /v1/traps/tax-savings`
;;   - `POST /v1/traps/reap`
(def (dispatch-trap-syscall-route (tbl : trap-syscall-table)
                                  (method : :string)
                                  (path : :string)
                                  (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/traps/telemetry"))
    (%trap-json-resp #t 200 (trap-table-telemetry tbl)))
   ((and (equal? method "POST") (equal? path "/v1/traps/reap"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%trap-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((nt (rc-opt-exact-int j "now_tick" #f 0 +rc-max-ts-ms+)))
          (if (eq? nt 'invalid)
            (%trap-json-resp #f 400 (hash ("error" "invalid-reap-params")))
            (%trap-json-resp #t 200
                             (trap-table-reap-expired! tbl now-tick: nt)))))))
   ((and (equal? method "POST") (equal? path "/v1/traps/tax-savings"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%trap-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((nt (rc-opt-exact-int j "n_thoughts" 'invalid 1 +rc-max-u32+))
              (ds (rc-opt-exact-int j "d_src" 'invalid 1 +rc-max-u32+))
              (dd (rc-opt-exact-int j "d_dst" 'invalid 1 +rc-max-u32+))
              (r  (rc-opt-exact-int j "rank" 'invalid 1 +rc-max-u32+))
              (jb (rc-opt-exact-int j "baseline_json_bytes" 4096 0 +rc-max-u64+))
              (rt (rc-opt-exact-int j "baseline_reprefill_tokens" 1024 0 +rc-max-u32+))
              (nl (rc-opt-exact-int j "n_layers" 40 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list nt ds dd r jb rt nl))
                  (> r ds) (> r dd))
            (%trap-json-resp #f 400 (hash ("error" "invalid-tax-savings-params")))
            (%trap-json-resp #t 200
                             (hash ("handoff_tax"
                                    (compute-handoff-tax-savings nt ds jb rt dd nl))
                                   ("adapter_compression"
                                    (compute-lowrank-adapter-compression ds dd r)))))))))
   (else #f)))
