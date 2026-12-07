;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0133:
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff
;;;   Engine (`Runtime.emmu +graceful-drain-checkpoint`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads, ZERO OpenSSL.

(import :tao3k/kontinuum/csrc/ffi-graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank)

(export graceful-drain-checkpoint-caps
        emmu-has-graceful-drain-checkpoint?
        GracefulHandoffTicket
        GracefulHandoffTicket?
        GracefulHandoffTicket-source-pid
        GracefulHandoffTicket-source-drain-state
        GracefulHandoffTicket-source-fence-epoch
        GracefulHandoffTicket-target-min-epoch
        GracefulHandoffTicket-sealed-sessions-count
        GracefulHandoffTicket-quarantined-sessions-count
        GracefulHandoffTicket-remaining-active-slots
        GracefulHandoffTicket-remaining-open-handles
        GracefulHandoffTicket-remaining-inflight-waves
        GracefulHandoffTicket-directory-digest
        GracefulHandoffTicket-sessions-merkle-root
        GracefulHandoffTicket-seal-sha256
        handoff-ticket->hash
        hash->handoff-ticket
        GracefulDrainCoordinator
        GracefulDrainCoordinator?
        GracefulDrainCoordinator-checkpoint-dir
        GracefulDrainCoordinator-writer-fence-epoch
        GracefulDrainCoordinator-drain-state
        GracefulDrainCoordinator-lock-held?
        acquire-graceful-drain-coordinator!
        release-graceful-drain-coordinator!
        graceful-drain-admit-request!
        graceful-drain-leave-request!
        graceful-drain-allow-fenced-write?
        begin-graceful-drain-and-seal!
        accept-graceful-handoff!
        graceful-drain-telemetry)

(def +gdc-state-active+   0)
(def +gdc-state-draining+ 1)
(def +gdc-state-sealed+   2)
(def +gdc-state-stopped+  3)

(def (graceful-drain-checkpoint-caps)
  (c-kont-gdc-caps))

(def (emmu-has-graceful-drain-checkpoint?)
  (= (c-kont-gdc-caps) 31))

(def (%state-code->sym c)
  (cond ((= c +gdc-state-active+)   'active)
        ((= c +gdc-state-draining+) 'draining)
        ((= c +gdc-state-sealed+)   'sealed)
        ((= c +gdc-state-stopped+)  'stopped)
        (else 'stopped)))

(def (%sym->state-code s)
  (cond ((eq? s 'active)   +gdc-state-active+)
        ((eq? s 'draining) +gdc-state-draining+)
        ((eq? s 'sealed)   +gdc-state-sealed+)
        ((eq? s 'stopped)  +gdc-state-stopped+)
        (else +gdc-state-stopped+)))

(def (%admit-code->sym c)
  (cond ((= c 0) 'ok)
        ((= c 1) 'reject-draining)
        ((= c 2) 'reject-stopped)
        ((= c 3) 'reject-lock-not-held)
        ((= c 4) 'reject-stale-epoch)
        (else 'reject-invalid-state)))

(def (%handoff-code->sym c)
  (cond ((= c 0) 'ok)
        ((= c 1) 'seal-mismatch)
        ((= c 2) 'stale-epoch)
        ((= c 3) 'state-not-sealed)
        ((= c 4) 'unsealed-sessions)
        ((= c 5) 'leaked-handles)
        ((= c 6) 'dir-mismatch)
        (else 'invalid)))

(def (%unpack-admitted v) (fxand v #xFF))
(def (%unpack-code v)     (fxand (fxarithmetic-shift-right v 8) #xFF))
(def (%unpack-http v)     (fxand (fxarithmetic-shift-right v 16) #xFFF))

(defstruct GracefulHandoffTicket
  (source-pid
   source-drain-state
   source-fence-epoch
   target-min-epoch
   sealed-sessions-count
   quarantined-sessions-count
   remaining-active-slots
   remaining-open-handles
   remaining-inflight-waves
   directory-digest
   sessions-merkle-root
   seal-sha256)
  final: #t)

(def (handoff-ticket->hash (t : GracefulHandoffTicket))
  (hash
    ("source_pid"                 (GracefulHandoffTicket-source-pid t))
    ("source_drain_state"         (symbol->string (GracefulHandoffTicket-source-drain-state t)))
    ("source_fence_epoch"         (GracefulHandoffTicket-source-fence-epoch t))
    ("target_min_epoch"           (GracefulHandoffTicket-target-min-epoch t))
    ("sealed_sessions_count"      (GracefulHandoffTicket-sealed-sessions-count t))
    ("quarantined_sessions_count" (GracefulHandoffTicket-quarantined-sessions-count t))
    ("remaining_active_slots"     (GracefulHandoffTicket-remaining-active-slots t))
    ("remaining_open_handles"     (GracefulHandoffTicket-remaining-open-handles t))
    ("remaining_inflight_waves"   (GracefulHandoffTicket-remaining-inflight-waves t))
    ("directory_digest"           (number->string (GracefulHandoffTicket-directory-digest t)))
    ("sessions_merkle_root"       (number->string (GracefulHandoffTicket-sessions-merkle-root t)))
    ("seal_sha256"                (GracefulHandoffTicket-seal-sha256 t))))

(def (%parse-u64-field h key default)
  (let ((v (hash-get h key)))
    (cond
     ((and (integer? v) (>= v 0)) v)
     ((string? v)
      (let ((n (string->number v)))
        (if (and (integer? n) (>= n 0)) n default)))
     (else default))))

(def (%parse-state-field h key)
  (let ((v (hash-get h key)))
    (cond
     ((symbol? v) v)
     ((string? v) (string->symbol v))
     ((integer? v) (%state-code->sym v))
     (else 'stopped))))

(def (hash->handoff-ticket h)
  (and (hash-table? h)
       (let ((seal (hash-get h "seal_sha256")))
         (and (string? seal)
              (make-GracefulHandoffTicket
                (%parse-u64-field h "source_pid" 0)
                (%parse-state-field h "source_drain_state")
                (%parse-u64-field h "source_fence_epoch" 0)
                (%parse-u64-field h "target_min_epoch" 0)
                (%parse-u64-field h "sealed_sessions_count" 0)
                (%parse-u64-field h "quarantined_sessions_count" 0)
                (%parse-u64-field h "remaining_active_slots" 0)
                (%parse-u64-field h "remaining_open_handles" 0)
                (%parse-u64-field h "remaining_inflight_waves" 0)
                (%parse-u64-field h "directory_digest" 0)
                (%parse-u64-field h "sessions_merkle_root" 0)
                seal)))))

(defstruct GracefulDrainCoordinator
  (mu
   checkpoint-dir
   lock-path
   epoch-path
   lock-fd
   owner-pid
   writer-fence-epoch
   directory-digest
   drain-state
   inflight-waves
   rejected-draining-count
   rejected-lock-count
   rejected-stale-epoch-count
   sealed-on-drain-count
   handoffs-completed
   handoffs-rejected
   last-handoff-ticket)
  final: #t)

(def (GracefulDrainCoordinator-lock-held? (c : GracefulDrainCoordinator))
  (>= (GracefulDrainCoordinator-lock-fd c) 0))

(def (%with-gdc-lock (c : GracefulDrainCoordinator) thunk)
  (let ((mu (GracefulDrainCoordinator-mu c)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((r (thunk))) (mutex-unlock! mu) r)))))

(def (%read-committed-epoch epoch-path)
  (if (not (file-exists? epoch-path))
    0
    (with-catch
      (lambda (_) 0)
      (lambda ()
        (let* ((raw (call-with-input-file epoch-path (lambda (p) (read-line p))))
               (n   (and (string? raw) (string->number raw))))
          (if (and (integer? n) (> n 0)) n 0))))))

(def (%write-committed-epoch! epoch-path epoch)
  (let ((tmp (string-append epoch-path ".tmp")))
    (call-with-output-file tmp
      (lambda (p)
        (display (number->string epoch) p)
        (newline p)))
    (rename-file tmp epoch-path)))

(def (%seal-ticket-bytes (t : GracefulHandoffTicket))
  (let* ((buf (make-u8vector 65 0))
         (rc  (c-kont-gdc-seal-ticket
                (GracefulHandoffTicket-source-pid t)
                (%sym->state-code (GracefulHandoffTicket-source-drain-state t))
                (GracefulHandoffTicket-source-fence-epoch t)
                (GracefulHandoffTicket-target-min-epoch t)
                (GracefulHandoffTicket-sealed-sessions-count t)
                (GracefulHandoffTicket-quarantined-sessions-count t)
                (GracefulHandoffTicket-remaining-active-slots t)
                (GracefulHandoffTicket-remaining-open-handles t)
                (GracefulHandoffTicket-remaining-inflight-waves t)
                (GracefulHandoffTicket-directory-digest t)
                (GracefulHandoffTicket-sessions-merkle-root t)
                buf)))
    (if (= rc 0)
      (bytes->string (subu8vector buf 0 64))
      "")))

(def (%insert-sorted-entry e acc)
  (cond
   ((null? acc) (list e))
   ((string<? (car e) (caar acc)) (cons e acc))
   (else (cons (car acc) (%insert-sorted-entry e (cdr acc))))))

(def (%sort-entries-by-sid entries)
  (let lp ((xs entries) (acc '()))
    (if (null? xs)
      acc
      (lp (cdr xs) (%insert-sorted-entry (car xs) acc)))))

(def (%compute-sessions-merkle-root entries)
  ;; Deterministic digest over sorted session records via Plane-1 SHA-256 key hash.
  (let* ((sorted (%sort-entries-by-sid entries))
         (out    (open-output-string)))
    (display "GDC_MERKLE_V1:" out)
    (for-each
      (lambda (e)
        (let ((sid (car e))
              (rec (cadr e)))
          (display sid out) (display ":" out)
          (display (DurableCheckpointRecord-tenant-domain rec) out) (display ":" out)
          (display (DurableCheckpointRecord-committed-seq rec) out) (display ":" out)
          (display (if (DurableCheckpointRecord-quarantine-latched? rec) "1" "0") out)
          (display ";" out)))
      sorted)
    (compute-dsc-session-key-hash (get-output-string out))))

;; Acquire exclusive POSIX kernel flock(LOCK_EX|LOCK_NB) and advance monotonic fence epoch.
(def (acquire-graceful-drain-coordinator! checkpoint-dir)
  (dsc-ensure-dir! checkpoint-dir)
  (let* ((lpath (string-append checkpoint-dir "/.emmu-writer.lock"))
         (epath (string-append checkpoint-dir "/.emmu-fence-epoch"))
         (fd    (c-kont-gdc-try-acquire-lock lpath)))
    (cond
     ((= fd -1)
      (values #f 409
              `((error . "writer-lock-contended")
                (lock-status . contended)
                (lock-path . ,lpath))))
     ((< fd 0)
      (values #f 500
              `((error . "writer-lock-io-error")
                (lock-status . io-error)
                (lock-path . ,lpath))))
     (else
      (let* ((prev-epoch (%read-committed-epoch epath))
             (next-epoch (+ prev-epoch 1))
             (pid        (c-kont-gdc-current-pid))
             (ddig       (c-kont-gdc-directory-digest checkpoint-dir)))
        (%write-committed-epoch! epath next-epoch)
        (values #t 200
                (make-GracefulDrainCoordinator
                  (make-mutex 'emmu-graceful-drain)
                  checkpoint-dir lpath epath fd pid next-epoch ddig
                  'active 0 0 0 0 0 0 0 #f)))))))

(def (release-graceful-drain-coordinator! (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      (let ((fd (GracefulDrainCoordinator-lock-fd coord)))
        (when (>= fd 0)
          (c-kont-gdc-release-lock fd)
          (set! (GracefulDrainCoordinator-lock-fd coord) -1))
        #t))))

(def (graceful-drain-allow-fenced-write? (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      (let* ((held  (if (>= (GracefulDrainCoordinator-lock-fd coord) 0) 1 0))
             (my-ep (GracefulDrainCoordinator-writer-fence-epoch coord))
             (cm-ep (%read-committed-epoch (GracefulDrainCoordinator-epoch-path coord))))
        (= (c-kont-gdc-allow-fenced-write held my-ep cm-ep) 1)))))

(def (graceful-drain-admit-request!
       (coord : GracefulDrainCoordinator)
       is-new-start?
       req-fence-epoch: (req-ep 0))
  (%with-gdc-lock coord
    (lambda ()
      (let* ((sc    (%sym->state-code (GracefulDrainCoordinator-drain-state coord)))
             (held  (if (>= (GracefulDrainCoordinator-lock-fd coord) 0) 1 0))
             (my-ep (GracefulDrainCoordinator-writer-fence-epoch coord))
             (cm-ep (%read-committed-epoch (GracefulDrainCoordinator-epoch-path coord)))
             ;; Also guard against zombie epoch even if caller passed 0
             (eff-req (if (and (= req-ep 0) (> cm-ep my-ep)) cm-ep req-ep))
             (pk    (c-kont-gdc-admit-request sc held my-ep (if is-new-start? 1 0) eff-req))
             (ok?   (= (%unpack-admitted pk) 1))
             (code  (%admit-code->sym (%unpack-code pk)))
             (http  (%unpack-http pk)))
        (if ok?
          (begin
            (set! (GracefulDrainCoordinator-inflight-waves coord)
                  (+ (GracefulDrainCoordinator-inflight-waves coord) 1))
            (values #t 200 `((admission . ok)
                             (writer-fence-epoch . ,my-ep)
                             (drain-state . ,(GracefulDrainCoordinator-drain-state coord)))))
          (begin
            (cond
             ((or (eq? code 'reject-draining) (eq? code 'reject-stopped))
              (set! (GracefulDrainCoordinator-rejected-draining-count coord)
                    (+ (GracefulDrainCoordinator-rejected-draining-count coord) 1)))
             ((eq? code 'reject-lock-not-held)
              (set! (GracefulDrainCoordinator-rejected-lock-count coord)
                    (+ (GracefulDrainCoordinator-rejected-lock-count coord) 1)))
             ((eq? code 'reject-stale-epoch)
              (set! (GracefulDrainCoordinator-rejected-stale-epoch-count coord)
                    (+ (GracefulDrainCoordinator-rejected-stale-epoch-count coord) 1))))
            (values #f http `((error . ,(symbol->string code))
                              (admission . ,code)
                              (writer-fence-epoch . ,my-ep)
                              (committed-dir-epoch . ,cm-ep)
                              (drain-state . ,(GracefulDrainCoordinator-drain-state coord))))))))))

(def (graceful-drain-leave-request! (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      (let ((cur (GracefulDrainCoordinator-inflight-waves coord)))
        (set! (GracefulDrainCoordinator-inflight-waves coord) (max 0 (- cur 1)))
        (GracefulDrainCoordinator-inflight-waves coord)))))

;; Full Graceful Drain:
;;   1) ACTIVE -> DRAINING (Plane-1 FSM; new /start immediately fails closed 503)
;;   2) Persist fresh Dual-Slot A/B FIPS 180-4 SHA-256 checkpoints for every live session
;;   3) Drain DualSiliconBank so active_slots == 0 && open_silicon_handles == 0
;;   4) DRAINING -> SEALED (Plane-1 FSM enforces inflight == 0, slots == 0, handles == 0)
;;   5) Seal 72B Handoff Ticket with Plane-1 FIPS 180-4 SHA-256
;;   6) Release POSIX kernel flock & step SEALED -> STOPPED
(def (begin-graceful-drain-and-seal!
       (coord : GracefulDrainCoordinator)
       (store : DurableCheckpointStore)
       (bank  : DualSiliconBank))
  (let-values (((d-ok? d-code d-err)
                (%with-gdc-lock coord
                  (lambda ()
                    (let* ((sc   (%sym->state-code (GracefulDrainCoordinator-drain-state coord)))
                           (held (if (>= (GracefulDrainCoordinator-lock-fd coord) 0) 1 0))
                           (ep   (GracefulDrainCoordinator-writer-fence-epoch coord))
                           (inf  (GracefulDrainCoordinator-inflight-waves coord))
                           (pk   (c-kont-gdc-step-drain-fsm sc held ep inf 0 0 +gdc-state-draining+)))
                      (if (= (%unpack-admitted pk) 1)
                        (begin
                          (set! (GracefulDrainCoordinator-drain-state coord) 'draining)
                          (values #t 200 #f))
                        (values #f (%unpack-http pk)
                                `((error . "cannot-begin-drain")
                                  (drain-state . ,(GracefulDrainCoordinator-drain-state coord))))))))))
    (if (not d-ok?)
      (values #f d-code d-err)
      (let* ((live-entries
              (let ((tbl (DurableCheckpointStore-live-sessions store))
                    (acc '()))
                (hash-for-each
                  (lambda (sid val)
                    (when (and (pair? val) (DurableCheckpointRecord? (car val)))
                      (set! acc (cons (cons sid val) acc))))
                  tbl)
                acc))
             (sealed-n 0)
             (quar-n   0)
             (sealed-pairs '()))
        ;; Persist every live session to Dual-Slot A/B storage cleanly with monotonic epoch_gen + 1
        (for-each
          (lambda (item)
            (let* ((sid  (car item))
                   (rec  (cadr item))
                   (geom (caddr item))
                   (esc  (cadddr item))
                   (next-rec
                    (make-DurableCheckpointRecord
                      (DurableCheckpointRecord-session-id rec)
                      (DurableCheckpointRecord-tenant-domain rec)
                      (DurableCheckpointRecord-session-key-hash rec)
                      (+ (DurableCheckpointRecord-epoch-gen rec) 1)
                      (DurableCheckpointRecord-total-tokens rec)
                      (DurableCheckpointRecord-committed-seq rec)
                      (DurableCheckpointRecord-chunk-tokens rec)
                      (DurableCheckpointRecord-slot-bytes rec)
                      (dsc-now-ms)
                      (DurableCheckpointRecord-ttl-ms rec)
                      (DurableCheckpointRecord-quarantine-latched? rec)
                      (DurableCheckpointRecord-audit-exact? rec)
                      (DurableCheckpointRecord-geometry-digest rec)
                      "")))
              (let-values (((p-ok? _pc _pr) (persist-durable-checkpoint! store next-rec geom esc)))
                (when p-ok?
                  (set! sealed-n (+ sealed-n 1))
                  (when (DurableCheckpointRecord-quarantine-latched? next-rec)
                    (set! quar-n (+ quar-n 1)))
                  (set! sealed-pairs (cons (list sid next-rec) sealed-pairs))))))
          live-entries)
        ;; Drain DualSiliconBank to 0 active slots & 0 open native handles
        (dual-silicon-bank-drain! bank)
        (let* ((btel        (dual-silicon-bank-telemetry bank))
               (rem-slots   (+ (cdr (assq 'active-slots btel))
                               (cdr (assq 'opening-slots btel))
                               (cdr (assq 'idle-slots btel))))
               (rem-handles (max 0 (- (cdr (assq 'opened-total btel))
                                      (cdr (assq 'closed-total btel)))))
               (mroot       (%compute-sessions-merkle-root sealed-pairs)))
          (%with-gdc-lock coord
            (lambda ()
              (let* ((sc   (%sym->state-code (GracefulDrainCoordinator-drain-state coord)))
                     (held (if (>= (GracefulDrainCoordinator-lock-fd coord) 0) 1 0))
                     (ep   (GracefulDrainCoordinator-writer-fence-epoch coord))
                     (inf  (GracefulDrainCoordinator-inflight-waves coord))
                     (pk1  (c-kont-gdc-step-drain-fsm sc held ep inf rem-slots rem-handles +gdc-state-sealed+)))
                (if (not (= (%unpack-admitted pk1) 1))
                  (values #f (%unpack-http pk1)
                          `((error . "drain-seal-precondition-failed")
                            (remaining-inflight-waves . ,inf)
                            (remaining-active-slots . ,rem-slots)
                            (remaining-open-handles . ,rem-handles)))
                  (let* ((_st1 (set! (GracefulDrainCoordinator-drain-state coord) 'sealed))
                         (raw-ticket
                          (make-GracefulHandoffTicket
                            (GracefulDrainCoordinator-owner-pid coord)
                            'sealed
                            ep
                            (+ ep 1)
                            sealed-n
                            quar-n
                            rem-slots
                            rem-handles
                            inf
                            (GracefulDrainCoordinator-directory-digest coord)
                            mroot
                            ""))
                         (seal-hex (%seal-ticket-bytes raw-ticket))
                         (signed-ticket
                          (make-GracefulHandoffTicket
                            (GracefulHandoffTicket-source-pid raw-ticket)
                            'sealed ep (+ ep 1) sealed-n quar-n
                            rem-slots rem-handles inf
                            (GracefulHandoffTicket-directory-digest raw-ticket)
                            mroot seal-hex)))
                    ;; Release POSIX kernel flock BEFORE transitioning SEALED -> STOPPED
                    (let ((fd (GracefulDrainCoordinator-lock-fd coord)))
                      (when (>= fd 0)
                        (c-kont-gdc-release-lock fd)
                        (set! (GracefulDrainCoordinator-lock-fd coord) -1)))
                    (let ((pk2 (c-kont-gdc-step-drain-fsm
                                 +gdc-state-sealed+ 0 ep inf rem-slots rem-handles +gdc-state-stopped+)))
                      (when (= (%unpack-admitted pk2) 1)
                        (set! (GracefulDrainCoordinator-drain-state coord) 'stopped))
                      (set! (GracefulDrainCoordinator-sealed-on-drain-count coord)
                            (+ (GracefulDrainCoordinator-sealed-on-drain-count coord) sealed-n))
                      (set! (GracefulDrainCoordinator-last-handoff-ticket coord) signed-ticket)
                      (values #t 200
                              `((drain-state . ,(GracefulDrainCoordinator-drain-state coord))
                                (lock-held? . #f)
                                (source-fence-epoch . ,ep)
                                (target-min-epoch . ,(+ ep 1))
                                (sealed-sessions-count . ,sealed-n)
                                (quarantined-sessions-count . ,quar-n)
                                (remaining-active-slots . ,rem-slots)
                                (remaining-open-handles . ,rem-handles)
                                (ticket . ,signed-ticket))))))))))))))

(def (%verify-and-rehydrate-all-tenants! (target-store : DurableCheckpointStore))
  (let* ((dir     (DurableCheckpointStore-store-dir target-store))
         (entries (if (file-exists? dir)
                    (with-catch (lambda (_) '()) (lambda () (directory-files dir)))
                    '()))
         (seen    (make-hash-table))
         (verified 0))
    (for-each
      (lambda (fname)
        (let ((n (string-length fname)))
          (cond
           ((and (> n 10) (string=? (substring fname (- n 10) n) ".ckpt.prev"))
            (hash-put! seen (substring fname 0 (- n 10)) #t))
           ((and (> n 5) (string=? (substring fname (- n 5) n) ".ckpt"))
            (hash-put! seen (substring fname 0 (- n 5)) #t)))))
      entries)
    (for-each
      (lambda (sid)
        (let* ((raw-a (dsc-read-file-string (durable-checkpoint-primary-path target-store sid)))
               (raw-b (dsc-read-file-string (durable-checkpoint-prev-path target-store sid))))
          (let-values (((pa? _ap _as a-rec _ag _ae)
                        (if raw-a (dsc-parse-checkpoint-json raw-a) (values #f #f #f #f #f #f)))
                       ((pb? _bp _bs b-rec _bg _be)
                        (if raw-b (dsc-parse-checkpoint-json raw-b) (values #f #f #f #f #f #f))))
            (let ((probe (or (and pa? a-rec) (and pb? b-rec))))
              (when probe
                (let-values (((ok? _c1 _res)
                              (recover-durable-checkpoint!
                                target-store sid
                                (DurableCheckpointRecord-tenant-domain probe)
                                (DurableCheckpointRecord-geometry-digest probe)
                                (DurableCheckpointRecord-committed-seq probe))))
                  (when ok?
                    (set! verified (+ verified 1)))))))))
      (hash-keys seen))
    verified))

;; Standby Daemon Handoff Acceptance:
;;   Requires target-coord holds the OS flock with target_fence_epoch > ticket.source_fence_epoch.
;;   Rehydrates Dual-Slot A/B directory across all tenants and verifies the signed ticket via Plane-1 FIPS 180-4 SHA-256.
(def (accept-graceful-handoff!
       (target-coord : GracefulDrainCoordinator)
       (target-store : DurableCheckpointStore)
       (ticket       : GracefulHandoffTicket))
  (let ((rehyd-n (%verify-and-rehydrate-all-tenants! target-store)))
    (%with-gdc-lock target-coord
      (lambda ()
        (let* ((held  (if (>= (GracefulDrainCoordinator-lock-fd target-coord) 0) 1 0))
               (t-ep  (GracefulDrainCoordinator-writer-fence-epoch target-coord))
               (t-dig (GracefulDrainCoordinator-directory-digest target-coord))
               (pk    (c-kont-gdc-verify-ticket
                        (GracefulHandoffTicket-source-pid ticket)
                        (%sym->state-code (GracefulHandoffTicket-source-drain-state ticket))
                        (GracefulHandoffTicket-source-fence-epoch ticket)
                        (GracefulHandoffTicket-target-min-epoch ticket)
                        (GracefulHandoffTicket-sealed-sessions-count ticket)
                        (GracefulHandoffTicket-quarantined-sessions-count ticket)
                        (GracefulHandoffTicket-remaining-active-slots ticket)
                        (GracefulHandoffTicket-remaining-open-handles ticket)
                        (GracefulHandoffTicket-remaining-inflight-waves ticket)
                        (GracefulHandoffTicket-directory-digest ticket)
                        (GracefulHandoffTicket-sessions-merkle-root ticket)
                        (GracefulHandoffTicket-seal-sha256 ticket)
                        held
                        t-ep
                        t-dig
                        rehyd-n))
               (ok?   (= (%unpack-admitted pk) 1))
               (st    (%handoff-code->sym (%unpack-code pk)))
               (http  (%unpack-http pk)))
          (if ok?
            (begin
              (set! (GracefulDrainCoordinator-handoffs-completed target-coord)
                    (+ (GracefulDrainCoordinator-handoffs-completed target-coord) 1))
              (set! (GracefulDrainCoordinator-last-handoff-ticket target-coord) ticket)
              (values #t 200
                      `((handoff-status . ok)
                        (source-fence-epoch . ,(GracefulHandoffTicket-source-fence-epoch ticket))
                        (target-fence-epoch . ,t-ep)
                        (lock-held? . #t)
                        (drain-state . ,(GracefulDrainCoordinator-drain-state target-coord))
                        (sealed-sessions-count . ,(GracefulHandoffTicket-sealed-sessions-count ticket))
                        (rehydrated-count . ,rehyd-n)
                        (quarantined-sessions-count . ,(GracefulHandoffTicket-quarantined-sessions-count ticket)))))
            (begin
              (set! (GracefulDrainCoordinator-handoffs-rejected target-coord)
                    (+ (GracefulDrainCoordinator-handoffs-rejected target-coord) 1))
              (values #f http
                      `((error . ,(string-append "handoff-" (symbol->string st)))
                        (handoff-status . ,st)
                        (source-fence-epoch . ,(GracefulHandoffTicket-source-fence-epoch ticket))
                        (target-fence-epoch . ,t-ep)
                        (rehydrated-count . ,rehyd-n))))))))))

(def (graceful-drain-telemetry (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      `((caps . ,(c-kont-gdc-caps))
        (checkpoint-dir . ,(GracefulDrainCoordinator-checkpoint-dir coord))
        (lock-held? . ,(>= (GracefulDrainCoordinator-lock-fd coord) 0))
        (owner-pid . ,(GracefulDrainCoordinator-owner-pid coord))
        (writer-fence-epoch . ,(GracefulDrainCoordinator-writer-fence-epoch coord))
        (committed-dir-epoch . ,(%read-committed-epoch (GracefulDrainCoordinator-epoch-path coord)))
        (directory-digest . ,(GracefulDrainCoordinator-directory-digest coord))
        (drain-state . ,(GracefulDrainCoordinator-drain-state coord))
        (inflight-waves . ,(GracefulDrainCoordinator-inflight-waves coord))
        (rejected-draining-count . ,(GracefulDrainCoordinator-rejected-draining-count coord))
        (rejected-lock-count . ,(GracefulDrainCoordinator-rejected-lock-count coord))
        (rejected-stale-epoch-count . ,(GracefulDrainCoordinator-rejected-stale-epoch-count coord))
        (sealed-on-drain-count . ,(GracefulDrainCoordinator-sealed-on-drain-count coord))
        (handoffs-completed . ,(GracefulDrainCoordinator-handoffs-completed coord))
        (handoffs-rejected . ,(GracefulDrainCoordinator-handoffs-rejected coord))))))
