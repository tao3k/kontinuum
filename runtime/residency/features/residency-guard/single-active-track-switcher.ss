;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Active / On-Demand Hibernate Track-Switch Coordinator
;;; (`runtime/residency-guard/single-active-track-switcher.ss`, `REQ-DELC-27`).
;;;
;;; Guarantees on a single low-memory unified-memory machine (e.g. 32 GiB Apple
;;; Silicon hosting a 35B MoE + 4B DecisionHead under a 5 GiB / 31% desktop floor):
;;;   1. `active_gpu_tracks <= 1` at EVERY observable point (NEVER double-mounts
;;;      primary + aux Metal simultaneously when co-residency is infeasible).
;;;   2. Borrow-drained outgoing hibernation: refuses switching (`'outgoing-track-borrowed`)
;;;      whenever the outgoing track holds active wave borrows (`borrows > 0`).
;;;   3. ABBA-deadlock-free two-phase switching: serializes concurrent switches via
;;;      SRFI-230 atomic CAS (`switching-b`) while running lazy-expert eviction,
;;;      cold `mmap` `MADV_DONTNEED`, physical Metal `hibernate!`, and incoming
;;;      `rehydrate!` strictly OUTSIDE `sw.mu` and `fg.mu`.
;;;   4. Live host-OS headroom verification BEFORE rehydrating the incoming track:
;;;      if `host-os-memory-headroom-snapshot` reports `'critical` or probe failure
;;;      (or non-nominal when `require-nominal-for-rehydrate?` is true), stops
;;;      fail-closed with `active_gpu_tracks == 0` (ZERO OOM / swap thrash).
;;;   5. Exact-once permanent atomic close fence (`closed-b`).
;;; Strictly ZERO direct C/FFI imports, ZERO unguarded mutex locks, `RUNTIME_IMPORTS_SERVER=0`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/memory-floor-governor
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export SingleActiveTrackPolicy.
        (struct-out single-active-track-entry)
        (struct-out track-switch-coordinator)
        make-single-active-track-switcher
        track-switcher-closed?
        track-switcher-switching?
        track-switcher-close!
        track-switcher-register-track!
        track-switcher-active-track
        track-switcher-active-count
        track-switcher-activate!
        track-switcher-hibernate-active!
        track-switcher-telemetry)

(.def (SingleActiveTrackPolicy. self)
  max-active-gpu-tracks:            1
  require-nominal-for-rehydrate?:   #t
  require-zero-borrows-for-switch?: #t)

(defstruct single-active-track-entry
  ((track-id       : :symbol)
   (role           : :symbol)   ;; 'primary or 'aux
   hibernate-fn                 ;; (-> bool) physical Metal release / hibernate
   rehydrate-fn                 ;; (-> bool) physical Metal remount / rehydrate
   lazy-evict-fn)               ;; (#f or (-> fixnum)) lazy expert + mmap cold flush
  final: #t)

(defstruct track-switch-coordinator
  ((gov                     : memory-floor-gov)
   policy
   mu
   switching-b
   closed-b
   tracks                       ;; eq? hash: track-id -> single-active-track-entry
   active-track                 ;; #f or symbol
   (switch-gen              : :fixnum)
   (switches-ok             : :fixnum)
   (switches-denied-borrow  : :fixnum)
   (switches-denied-press   : :fixnum)
   (switches-denied-busy    : :fixnum)
   (switches-rollback       : :fixnum)
   (hibernates-ok           : :fixnum)
   (last-rss-before-mib     : :fixnum)
   (last-rss-after-hib-mib  : :fixnum)
   (last-rss-after-reh-mib  : :fixnum))
  final: #t)

(def (make-single-active-track-switcher (gov : memory-floor-gov)
                                        (policy SingleActiveTrackPolicy.))
  => track-switch-coordinator
  (make-track-switch-coordinator
    gov policy
    (make-completion-fifo-gate 'single-active-track-switcher)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-hash-table-eq)
    #f
    0 0 0 0 0 0 0 0 0 0))

(def (track-switcher-closed? (sw : track-switch-coordinator)) => :boolean
  (or (fx= (atomic-fxbox-ref (track-switch-coordinator-closed-b sw) (memory-order acquire)) 1)
      (floor-governor-closed? (track-switch-coordinator-gov sw))))

(def (track-switcher-switching? (sw : track-switch-coordinator)) => :boolean
  (not (fx= (atomic-fxbox-ref (track-switch-coordinator-switching-b sw) (memory-order acquire)) 0)))

(def (track-switcher-close! (sw : track-switch-coordinator)) => :boolean
  (let ((was (atomic-fxbox-swap! (track-switch-coordinator-closed-b sw) 1
                                 (memory-order acquire-release))))
    (fx= was 0)))

(def (track-switcher-active-track (sw : track-switch-coordinator))
  (with-completion-fifo-gate (track-switch-coordinator-mu sw)
    (track-switch-coordinator-active-track sw)))

(def (track-switcher-active-count (sw : track-switch-coordinator)) => :fixnum
  (if (track-switcher-active-track sw) 1 0))

;; Register a track entry. If `initially-active?` is `#t`, ONLY permits setting it
;; active when NO other track is currently active (enforcing `active_gpu_tracks <= 1`).
(def (track-switcher-register-track! (sw : track-switch-coordinator)
                                     (track-id : :symbol)
                                     (role : :symbol)
                                     hibernate-fn
                                     rehydrate-fn
                                     (lazy-evict-fn #f)
                                     (initially-active? : :boolean := #f))
  => :boolean
  (if (or (track-switcher-closed? sw)
          (not (procedure? hibernate-fn))
          (not (procedure? rehydrate-fn)))
    #f
    (with-completion-fifo-gate (track-switch-coordinator-mu sw)
      (cond
        ((track-switcher-closed? sw) #f)
        ;; Refuse mutating track registrations mid-switch (`switching-b == 1`)!
        ((track-switcher-switching? sw) #f)
        ((and initially-active?
              (track-switch-coordinator-active-track sw)
              (not (eq? (track-switch-coordinator-active-track sw) track-id)))
         ;; Strictly refuse registering a second active GPU track (`active_gpu_tracks <= 1`)!
         #f)
        (else
         (hash-put! (track-switch-coordinator-tracks sw)
                    track-id
                    (make-single-active-track-entry
                      track-id role hibernate-fn rehydrate-fn lazy-evict-fn))
         (when initially-active?
           (set! (track-switch-coordinator-active-track sw) track-id))
         #t)))))

(def (%rss-mib-safe) => :fixnum
  (:- (quotient (max 0 (host-os-process-rss-bytes (host-process-current-pid))) 1048576) :fixnum))

(def (%run-cb-bool fn) => :boolean
  (and (with-catch
         (lambda (e)
           (display (string-append "[track-switcher] track callback fault: "
                                   (error-message e) "\n")
                    (host-console-error-port))
           #f)
         (lambda () (if (fn) #t #f)))
       #t))

(def (%run-lazy-evict! fn) => :void
  (when (procedure? fn)
    (with-catch
      (lambda (e)
        (display (string-append "[track-switcher] lazy-evict callback fault: "
                                (error-message e) "\n")
                 (host-console-error-port)))
      (lambda () (fn))))
  (void))

(def (%hibernate-entry! (gov : memory-floor-gov) (ent : single-active-track-entry)) => :boolean
  (let ((tid  (single-active-track-entry-track-id ent))
        (role (single-active-track-entry-role ent)))
    (%run-lazy-evict! (single-active-track-entry-lazy-evict-fn ent))
    (if (eq? role 'aux)
      ;; Route auxiliary track hibernation through MemoryFloorGovernor when mounted there,
      ;; falling back directly to the track's physical hibernate callback if not mounted in fg.
      (let ((cur-st (floor-governor-model-state gov tid)))
        (cond
          ((eq? cur-st 'hibernated) #t)
          ((eq? cur-st 'active) (floor-governor-request-aux-hibernate! gov tid))
          (else (%run-cb-bool (single-active-track-entry-hibernate-fn ent)))))
      (%run-cb-bool (single-active-track-entry-hibernate-fn ent)))))

(def (%rehydrate-entry! (gov : memory-floor-gov) (ent : single-active-track-entry)) => :boolean
  (let ((tid  (single-active-track-entry-track-id ent))
        (role (single-active-track-entry-role ent)))
    (if (eq? role 'aux)
      (let ((cur-st (floor-governor-model-state gov tid)))
        (cond
          ((eq? cur-st 'active) #t)
          ((eq? cur-st 'hibernated) (floor-governor-rehydrate-aux! gov tid))
          (else (%run-cb-bool (single-active-track-entry-rehydrate-fn ent)))))
      (%run-cb-bool (single-active-track-entry-rehydrate-fn ent)))))

;; Hibernate whichever track is currently active (bringing `active_gpu_tracks -> 0`).
;; Dekker 2-phase barrier — fence `active-track -> #f` FIRST so no new GPU
;; wave can acquire a borrow, THEN re-check `floor-governor-model-borrows == 0` BEFORE
;; physical hibernation (restoring `active-track` if borrows > 0 or hibernate fails).
;; Returns `(values ok? reason)`.
(def (track-switcher-hibernate-active! (sw : track-switch-coordinator))
  (if (track-switcher-closed? sw)
    (values #f 'closed)
    (let ((swb (track-switch-coordinator-switching-b sw)))
      (if (not (fx= (atomic-fxbox-compare-and-swap! swb 0 1 (memory-order acquire-release)) 0))
        (begin
          (with-completion-fifo-gate (track-switch-coordinator-mu sw)
            (set! (track-switch-coordinator-switches-denied-busy sw)
              (fx+ (track-switch-coordinator-switches-denied-busy sw) 1)))
          (values #f 'switch-in-progress))
        (try
          (let-values (((cur-id cur-ent)
                        (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                          (let* ((aid (track-switch-coordinator-active-track sw))
                                 (ent (and aid (hash-get (track-switch-coordinator-tracks sw) aid))))
                            ;; Stage 1 Dekker Fence: block all new waves on `aid` before borrow check!
                            (when (and aid (single-active-track-entry? ent))
                              (set! (track-switch-coordinator-active-track sw) #f))
                            (values aid ent)))))
            (cond
              ((not cur-id) (values #t 'already-idle))
              ((not (single-active-track-entry? cur-ent)) (values #f 'unknown-track))
              ((fx> (floor-governor-model-borrows (track-switch-coordinator-gov sw) cur-id) 0)
               ;; Phase 2a: Concurrent wave already holds borrow -> restore active-track & deny!
               (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                 (unless (track-switcher-closed? sw)
                   (set! (track-switch-coordinator-active-track sw) cur-id))
                 (set! (track-switch-coordinator-switches-denied-borrow sw)
                   (fx+ (track-switch-coordinator-switches-denied-borrow sw) 1)))
               (values #f 'outgoing-track-borrowed))
              (else
               ;; Phase 2b: `borrows == 0` AND new waves fenced out -> safe physical hibernate!
               (let* ((rss0 (%rss-mib-safe))
                      (ok?  (%hibernate-entry! (track-switch-coordinator-gov sw) cur-ent))
                      (rss1 (%rss-mib-safe)))
                 (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                   (set! (track-switch-coordinator-last-rss-before-mib sw) rss0)
                   (set! (track-switch-coordinator-last-rss-after-hib-mib sw) rss1)
                   (if ok?
                     (begin
                       (set! (track-switch-coordinator-active-track sw) #f)
                       (set! (track-switch-coordinator-hibernates-ok sw)
                         (fx+ (track-switch-coordinator-hibernates-ok sw) 1))
                       (values #t 'hibernated))
                     (begin
                       (unless (track-switcher-closed? sw)
                         (set! (track-switch-coordinator-active-track sw) cur-id))
                       (set! (track-switch-coordinator-switches-rollback sw)
                         (fx+ (track-switch-coordinator-switches-rollback sw) 1))
                       (values #f 'outgoing-hibernate-failed))))))))
          (finally
            (atomic-fxbox-set! swb 0 (memory-order release))))))))

;; Atomically switch single-active GPU residency to `target-id`:
;;   1. O(1) fast-path if already active (`'already-active`).
;;   2. Dekker 2-phase barrier: fence `active-track -> #f`, verify `borrows == 0`,
;;      physically hibernate outgoing track OUTSIDE locks (`active -> 0`).
;;   3. Refresh live host OS headroom; fail closed (`active == 0`) on non-nominal/critical.
;;   4. Physical rehydrate incoming `target-id` OUTSIDE locks (`active -> target-id`);
;;      if `close!` raced during rehydration, immediately roll back via physical
;;      `%hibernate-entry!` so ZERO zombie GPU tracks ever leak in UMA!
;; Returns `(values ok? reason)`.
(def (track-switcher-activate! (sw : track-switch-coordinator) (target-id : :symbol))
  (if (track-switcher-closed? sw)
    (values #f 'closed)
    (let ((swb (track-switch-coordinator-switching-b sw)))
      (if (not (fx= (atomic-fxbox-compare-and-swap! swb 0 1 (memory-order acquire-release)) 0))
        (begin
          (with-completion-fifo-gate (track-switch-coordinator-mu sw)
            (set! (track-switch-coordinator-switches-denied-busy sw)
              (fx+ (track-switch-coordinator-switches-denied-busy sw) 1)))
          (values #f 'switch-in-progress))
        (try
          (let-values (((cur-id cur-ent tgt-ent)
                        (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                          (let* ((aid (track-switch-coordinator-active-track sw))
                                 (tbl (track-switch-coordinator-tracks sw))
                                 (cen (and aid (hash-get tbl aid)))
                                 (ten (hash-get tbl target-id)))
                            ;; Stage 1 Dekker Fence when switching away from a live outgoing track!
                            (when (and (single-active-track-entry? ten) aid (not (eq? aid target-id)))
                              (set! (track-switch-coordinator-active-track sw) #f))
                            (values aid cen ten)))))
            (cond
              ((not (single-active-track-entry? tgt-ent))
               (values #f 'unknown-track))
              ((eq? cur-id target-id)
               (values #t 'already-active))
              ((and cur-id
                    (fx> (floor-governor-model-borrows (track-switch-coordinator-gov sw) cur-id) 0))
               (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                 (unless (track-switcher-closed? sw)
                   (set! (track-switch-coordinator-active-track sw) cur-id))
                 (set! (track-switch-coordinator-switches-denied-borrow sw)
                   (fx+ (track-switch-coordinator-switches-denied-borrow sw) 1)))
               (values #f 'outgoing-track-borrowed))
              (else
               (let* ((gov   (track-switch-coordinator-gov sw))
                      (pol   (track-switch-coordinator-policy sw))
                      (rss0  (%rss-mib-safe))
                      (hib?  (if (and cur-id (single-active-track-entry? cur-ent))
                               (%hibernate-entry! gov cur-ent)
                               #t))
                      (rss1  (%rss-mib-safe)))
                 (if (not hib?)
                   (begin
                     (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                       (unless (track-switcher-closed? sw)
                         (set! (track-switch-coordinator-active-track sw) cur-id))
                       (set! (track-switch-coordinator-last-rss-before-mib sw) rss0)
                       (set! (track-switch-coordinator-last-rss-after-hib-mib sw) rss1)
                       (set! (track-switch-coordinator-switches-rollback sw)
                         (fx+ (track-switch-coordinator-switches-rollback sw) 1)))
                     (values #f 'outgoing-hibernate-failed))
                   (begin
                     ;; Outgoing track is now physically hibernated (`active_gpu_tracks == 0`)
                     (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                       (set! (track-switch-coordinator-active-track sw) #f)
                       (set! (track-switch-coordinator-last-rss-before-mib sw) rss0)
                       (set! (track-switch-coordinator-last-rss-after-hib-mib sw) rss1)
                       (when cur-id
                         (set! (track-switch-coordinator-hibernates-ok sw)
                           (fx+ (track-switch-coordinator-hibernates-ok sw) 1))))
                     ;; Live host OS headroom check BEFORE rehydrating incoming track
                     (let-values (((_tot-mib avail-mib pressure) (host-os-memory-headroom-snapshot)))
                       (floor-governor-update-live-telemetry! gov avail-mib pressure)
                       (let* ((req-nom? (.@ pol require-nominal-for-rehydrate?))
                              (press-ok? (and (fx> avail-mib 0)
                                              (not (eq? pressure 'critical))
                                              (or (not req-nom?) (eq? pressure 'nominal)))))
                         (if (or (track-switcher-closed? sw) (not press-ok?))
                           (begin
                             (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                               (set! (track-switch-coordinator-switches-denied-press sw)
                                 (fx+ (track-switch-coordinator-switches-denied-press sw) 1)))
                             (values #f 'host-pressure-denied))
                           (let* ((reh? (%rehydrate-entry! gov tgt-ent))
                                  (rss2 (%rss-mib-safe))
                                  (closed-after? (track-switcher-closed? sw)))
                             ;; Close raced during physical rehydration -> immediately
                             ;; hibernate `tgt-ent` off-lock so ZERO zombie GPU models leak!
                             (when (and reh? closed-after?)
                               (%hibernate-entry! gov tgt-ent))
                             (with-completion-fifo-gate (track-switch-coordinator-mu sw)
                               (set! (track-switch-coordinator-last-rss-after-reh-mib sw) rss2)
                               (if (and reh? (not closed-after?) (not (track-switcher-closed? sw)))
                                 (begin
                                   (set! (track-switch-coordinator-active-track sw) target-id)
                                   (set! (track-switch-coordinator-switch-gen sw)
                                     (fx+ (track-switch-coordinator-switch-gen sw) 1))
                                   (set! (track-switch-coordinator-switches-ok sw)
                                     (fx+ (track-switch-coordinator-switches-ok sw) 1))
                                   (values #t 'switched))
                                 (begin
                                   (set! (track-switch-coordinator-active-track sw) #f)
                                   (set! (track-switch-coordinator-switches-rollback sw)
                                     (fx+ (track-switch-coordinator-switches-rollback sw) 1))
                                   (values #f (if closed-after? 'closed-during-rehydrate 'rehydrate-failed)))))))))))))))
          (finally
            (atomic-fxbox-set! swb 0 (memory-order release))))))))

(def (track-switcher-telemetry (sw : track-switch-coordinator))
  (with-completion-fifo-gate (track-switch-coordinator-mu sw)
    (let ((aid (track-switch-coordinator-active-track sw)))
      (hash ("active_track"           (if aid (symbol->string aid) "none"))
            ("active_gpu_tracks"      (if aid 1 0))
            ("closed"                 (track-switcher-closed? sw))
            ("switch_gen"             (track-switch-coordinator-switch-gen sw))
            ("switches_ok"            (track-switch-coordinator-switches-ok sw))
            ("switches_denied_borrow" (track-switch-coordinator-switches-denied-borrow sw))
            ("switches_denied_press"  (track-switch-coordinator-switches-denied-press sw))
            ("switches_denied_busy"   (track-switch-coordinator-switches-denied-busy sw))
            ("switches_rollback"      (track-switch-coordinator-switches-rollback sw))
            ("hibernates_ok"          (track-switch-coordinator-hibernates-ok sw))
            ("last_rss_before_mib"    (track-switch-coordinator-last-rss-before-mib sw))
            ("last_rss_after_hib_mib" (track-switch-coordinator-last-rss-after-hib-mib sw))
            ("last_rss_after_reh_mib" (track-switch-coordinator-last-rss-after-reh-mib sw))))))
