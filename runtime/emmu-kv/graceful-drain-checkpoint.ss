;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature for ADR-0133 (slimmed in ADR-0156):
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff
;;;   Engine (`Runtime.emmu +graceful-drain-checkpoint`).
;;;
;;; Minimal-POSIX FFI Boundary: ONLY `open`/`flock`/`close`/`getpid` live in C;
;;; ALL Drain FSM, Admission, Zombie Write Guard, Directory Digest & 72-Byte
;;; Handoff Ticket SHA-256 Sealing/Verification run in pure Gerbil-Scheme via
;;; `:std/crypto/digest` & `:std/encoding/hex`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-put-u64-le! u8-ref-u64-le)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-directory-files host-storage-file-exists? host-storage-release-lock! host-storage-rename-file host-storage-try-acquire-lock!)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export graceful-drain-checkpoint-caps
        emmu-has-graceful-drain-checkpoint?
        graceful-drain-directory-digest
        graceful-drain-seal-ticket
        graceful-drain-verify-ticket-seal-pure
        graceful-drain-verify-ticket-pure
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
        graceful-drain-telemetry
        graceful-drain-state-valid?
        graceful-drain-checkpoint-sealed?
        graceful-drain-checkpoint-fault-count
        reset-graceful-drain-checkpoint-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))
(def *graceful-drain-checkpoint-fault-count* (make-atomic-fxbox 0))
(def (graceful-drain-checkpoint-fault-count) => :fixnum
  (atomic-fxbox-ref *graceful-drain-checkpoint-fault-count* (memory-order acquire)))
(def (reset-graceful-drain-checkpoint-fault-count!) => :void
  (atomic-fxbox-set! *graceful-drain-checkpoint-fault-count* 0 (memory-order release))
  (void))
(def (%graceful-drain-checkpoint-record-fault-zero! _e) => :fixnum
  (atomic-fxbox-fetch-add! *graceful-drain-checkpoint-fault-count* 1 (memory-order relaxed)) 0)
(def (%graceful-drain-checkpoint-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *graceful-drain-checkpoint-fault-count* 1 (memory-order relaxed)) #f)
(def (%graceful-drain-checkpoint-record-fault-empty-list! _e) => :list
  (atomic-fxbox-fetch-add! *graceful-drain-checkpoint-fault-count* 1 (memory-order relaxed)) '())

(def +gdc-caps-all+           31)
(def +gdc-ticket-magic+       #x4B474443)
(def +gdc-ticket-version+     1)
(def +gdc-dir-domain+         (string->utf8 "KONTINUUM_EMMU_GDC_DIR_V1:"))
(def +gdc-dir-domain-len+     (u8vector-length +gdc-dir-domain+))
(def +gdc-ticket-domain+      (string->utf8 "KONTINUUM_EMMU_GDC_TICKET_V1:"))
(def +gdc-ticket-domain-len+  (u8vector-length +gdc-ticket-domain+))
(def +gdc-ticket-frame-bytes+ (fx+ +gdc-ticket-domain-len+ 72))
(def +gdc-state-active+       0)
(def +gdc-state-draining+     1)
(def +gdc-state-sealed+       2)
(def +gdc-state-stopped+      3)

;; Load-time immutable O(1) state LUTs (zero runtime mutation, zero symbol-intern DoS).
(def +gdc-state-code-vec+ '#(active draining sealed stopped))
(def +gdc-state-sym-lut+
  (let ((t (make-hash-table-eq size: 8)))
    (hash-put! t 'active   +gdc-state-active+)
    (hash-put! t 'draining +gdc-state-draining+)
    (hash-put! t 'sealed   +gdc-state-sealed+)
    (hash-put! t 'stopped  +gdc-state-stopped+)
    t))
(def +gdc-state-str-lut+
  (let ((t (make-hash-table size: 8)))
    (hash-put! t "active"   'active)
    (hash-put! t "draining" 'draining)
    (hash-put! t "sealed"   'sealed)
    (hash-put! t "stopped"  'stopped)
    t))

(def (graceful-drain-state-valid? s) => :boolean
  (and (symbol? s) (hash-key? +gdc-state-sym-lut+ s)))

(def (graceful-drain-checkpoint-sealed?) => :boolean
  (and (fx= +gdc-caps-all+ 31)
       (fx= (vector-length +gdc-state-code-vec+) 4)
       (fx= (hash-length +gdc-state-sym-lut+) 4)
       (fx= (hash-length +gdc-state-str-lut+) 4)))

(def (graceful-drain-checkpoint-caps) => :fixnum
  +gdc-caps-all+)

(def (emmu-has-graceful-drain-checkpoint?) => :boolean
  (fx= (graceful-drain-checkpoint-caps) +gdc-caps-all+))

(def (%gdc-put-le32! buf off v) (u8-put-u32-le! buf off v))
(def (%gdc-put-le64! buf off v) (u8-put-u64-le! buf off v))
(def (%gdc-load-le64 u)         (u8-ref-u64-le u 0))
(def (%gdc-hex->u8-32 s)        (hex-decode-fixed s 32))

;; Single-allocation domain-prefixed directory digest (fail-closed on empty/non-string path).
(def (graceful-drain-directory-digest dir-path)
  (unless (and (string? dir-path) (fx> (string-length dir-path) 0))
    (error "graceful-drain-directory-digest: expected non-empty dir-path string" dir-path))
  (let* ((pbytes (string->utf8 dir-path))
         (plen   (u8vector-length pbytes))
         (frame  (make-u8vector (fx+ +gdc-dir-domain-len+ plen) 0)))
    (subu8vector-move! +gdc-dir-domain+ 0 +gdc-dir-domain-len+ frame 0)
    (subu8vector-move! pbytes 0 plen frame +gdc-dir-domain-len+)
    (let ((v (%gdc-load-le64 (host-crypto-sha256 frame))))
      (if (= v 0) 1 v))))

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

;; Single-buffer 102B domain-prefixed SHA-256 ticket hash (eliminates u8vector-append).
(def (%gdc-ticket-hash-u8 (t : GracefulHandoffTicket))
  (let ((buf (make-u8vector +gdc-ticket-frame-bytes+ 0))
        (off +gdc-ticket-domain-len+))
    (subu8vector-move! +gdc-ticket-domain+ 0 off buf 0)
    (%gdc-put-le32! buf (fx+ off 0)  +gdc-ticket-magic+)
    (%gdc-put-le32! buf (fx+ off 4)  +gdc-ticket-version+)
    (%gdc-put-le32! buf (fx+ off 8)  (GracefulHandoffTicket-source-pid t))
    (%gdc-put-le32! buf (fx+ off 12) (%sym->state-code (GracefulHandoffTicket-source-drain-state t)))
    (%gdc-put-le64! buf (fx+ off 16) (GracefulHandoffTicket-source-fence-epoch t))
    (%gdc-put-le64! buf (fx+ off 24) (GracefulHandoffTicket-target-min-epoch t))
    (%gdc-put-le32! buf (fx+ off 32) (GracefulHandoffTicket-sealed-sessions-count t))
    (%gdc-put-le32! buf (fx+ off 36) (GracefulHandoffTicket-quarantined-sessions-count t))
    (%gdc-put-le32! buf (fx+ off 40) (GracefulHandoffTicket-remaining-active-slots t))
    (%gdc-put-le32! buf (fx+ off 44) (GracefulHandoffTicket-remaining-open-handles t))
    (%gdc-put-le32! buf (fx+ off 48) (GracefulHandoffTicket-remaining-inflight-waves t))
    (%gdc-put-le32! buf (fx+ off 52) 0)
    (%gdc-put-le64! buf (fx+ off 56) (GracefulHandoffTicket-directory-digest t))
    (%gdc-put-le64! buf (fx+ off 64) (GracefulHandoffTicket-sessions-merkle-root t))
    (host-crypto-sha256 buf)))

(def (graceful-drain-seal-ticket (t : GracefulHandoffTicket))
  (hex-encode (%gdc-ticket-hash-u8 t)))

;; Shared pure pre-lock structural validator (rejects negative epochs/counts/pid).
(def (%gdc-ticket-structural-check (t : GracefulHandoffTicket))
  (let ((claimed (%gdc-hex->u8-32 (GracefulHandoffTicket-seal-sha256 t)))
        (pid     (GracefulHandoffTicket-source-pid t))
        (src-ep  (GracefulHandoffTicket-source-fence-epoch t))
        (tmin-ep (GracefulHandoffTicket-target-min-epoch t))
        (sealed  (GracefulHandoffTicket-sealed-sessions-count t))
        (quar    (GracefulHandoffTicket-quarantined-sessions-count t)))
    (cond
     ((not claimed) (values #f 'seal-mismatch 422))
     ((not (eq? (GracefulHandoffTicket-source-drain-state t) 'sealed))
      (values #f 'state-not-sealed 409))
     ((or (not (= (GracefulHandoffTicket-remaining-active-slots t) 0))
          (not (= (GracefulHandoffTicket-remaining-open-handles t) 0))
          (not (= (GracefulHandoffTicket-remaining-inflight-waves t) 0)))
      (values #f 'leaked-handles 409))
     ((or (<= pid 0) (< sealed 0) (< quar 0) (> quar sealed))
      (values #f 'invalid 422))
     ((or (<= src-ep 0) (<= tmin-ep src-ep))
      (values #f 'stale-epoch 409))
     (else (values claimed 'ok 200)))))

;; Pure pre-lock structural + cryptographic SHA-256 seal verification:
;; Must pass BEFORE standby takeover touches live serving state or OS flock.
(def (graceful-drain-verify-ticket-seal-pure (t : GracefulHandoffTicket))
  (let-values (((claimed st http) (%gdc-ticket-structural-check t)))
    (cond
     ((not claimed) (values #f st http))
     ((not (dsc-ct-eq-u8? claimed (%gdc-ticket-hash-u8 t)))
      (values #f 'seal-mismatch 422))
     (else (values #t 'ok 200)))))

(def (graceful-drain-verify-ticket-pure (t : GracefulHandoffTicket)
                                        target-lock-held? target-fence-epoch
                                        expected-dir-digest rehydrated-count
                                        actual-merkle-root: (actual-mroot #f)
                                        actual-quarantined-count: (actual-quar #f))
  (let-values (((claimed st http) (%gdc-ticket-structural-check t)))
    (if (not claimed)
      (values #f st http)
      (let ((src-ep  (GracefulHandoffTicket-source-fence-epoch t))
            (tmin-ep (GracefulHandoffTicket-target-min-epoch t))
            (sealed  (GracefulHandoffTicket-sealed-sessions-count t))
            (quar    (GracefulHandoffTicket-quarantined-sessions-count t)))
        (cond
         ((not (= (GracefulHandoffTicket-directory-digest t) expected-dir-digest))
          (values #f 'dir-mismatch 409))
         ((or (not target-lock-held?)
              (<= target-fence-epoch src-ep)
              (< target-fence-epoch tmin-ep))
          (values #f 'stale-epoch 409))
         ((not (dsc-ct-eq-u8? claimed (%gdc-ticket-hash-u8 t)))
          (values #f 'seal-mismatch 422))
         ((< rehydrated-count sealed)
          (values #f 'unsealed-sessions 409))
         ((and actual-mroot
               (not (= (GracefulHandoffTicket-sessions-merkle-root t) actual-mroot)))
          (values #f 'merkle-mismatch 409))
         ((and actual-quar (< actual-quar quar))
          (values #f 'quarantine-mismatch 409))
         (else (values #t 'ok 200)))))))

(def (%gdc-admit-request-pure state-sym lock-held? writer-ep is-new-start? req-ep)
  (cond
   ((or (eq? state-sym 'sealed) (eq? state-sym 'stopped))
    (values #f 'reject-stopped 503))
   ((not (or (eq? state-sym 'active) (eq? state-sym 'draining)))
    (values #f 'reject-invalid-state 400))
   ((not lock-held?)
    (values #f 'reject-lock-not-held 409))
   ((or (= writer-ep 0) (and (not (= req-ep 0)) (not (= req-ep writer-ep))))
    (values #f 'reject-stale-epoch 409))
   ((and (eq? state-sym 'draining) is-new-start?)
    (values #f 'reject-draining 503))
   (else (values #t 'ok 200))))

(def (%gdc-step-fsm-pure cur-state lock-held? writer-ep inf slots handles target-state)
  (cond
   ((and (eq? cur-state 'active) (eq? target-state 'draining))
    (cond
     ((not lock-held?) (values #f cur-state 409))
     ((= writer-ep 0)  (values #f cur-state 409))
     (else             (values #t 'draining 200))))
   ((and (eq? cur-state 'draining) (eq? target-state 'sealed))
    (cond
     ((not lock-held?) (values #f cur-state 409))
     ((= writer-ep 0)  (values #f cur-state 409))
     ((or (not (= inf 0)) (not (= slots 0)) (not (= handles 0)))
      (values #f cur-state 409))
     (else             (values #t 'sealed 200))))
   ((and (eq? cur-state 'sealed) (eq? target-state 'stopped))
    (if lock-held?
      (values #f cur-state 409)
      (values #t 'stopped 200)))
   (else (values #f cur-state 409))))

(def (%gdc-allow-fenced-write-pure lock-held? writer-ep committed-ep)
  (and lock-held? (> writer-ep 0) (>= writer-ep committed-ep)))

(def (%state-code->sym c)
  (if (and (fixnum? c) (fx>= c 0) (fx< c 4))
    (vector-ref +gdc-state-code-vec+ c)
    'stopped))

(def (%sym->state-code s) => :fixnum
  (if (symbol? s)
    (:- (hash-ref +gdc-state-sym-lut+ s +gdc-state-stopped+) :fixnum)
    +gdc-state-stopped+))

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
     ((symbol? v) (if (hash-key? +gdc-state-sym-lut+ v) v 'stopped))
     ((string? v) (hash-ref +gdc-state-str-lut+ v 'stopped))
     ((fixnum? v) (%state-code->sym v))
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

(def (%gdc-lock-active? fd)
  (and fd (not (and (fixnum? fd) (fx< fd 0)))))

(def (%gdc-try-acquire-lock! lpath)
  (host-storage-try-acquire-lock! lpath))

(def (%gdc-release-lock! dev)
  (when (%gdc-lock-active? dev)
    (host-storage-release-lock! dev)))

(def (GracefulDrainCoordinator-lock-held? (c : GracefulDrainCoordinator))
  (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd c)))

(def (%with-gdc-lock (c : GracefulDrainCoordinator) thunk)
  (with-completion-fifo-gate (GracefulDrainCoordinator-mu c)
    (thunk)))

(def (%read-committed-epoch epoch-path)
  (if (not (host-storage-file-exists? epoch-path))
    0
    (with-catch
      %graceful-drain-checkpoint-record-fault-zero!
      (lambda ()
        (let* ((raw (host-storage-call-with-input-file epoch-path (lambda (p) (read-line p))))
               (n   (and (string? raw) (string->number raw))))
          (if (and (integer? n) (> n 0)) n 0))))))

(def %gdc-tmp-seq (make-atomic-fxbox 0))

(def (%write-committed-epoch! epoch-path epoch)
  (let* ((seq (fx+ (atomic-fxbox-fetch-add! %gdc-tmp-seq 1 (memory-order relaxed)) 1))
         (tmp (string-append epoch-path ".gdc." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
         (ok? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (p)
          (display (number->string epoch) p)
          (newline p)
          (force-output p)))
      (host-storage-rename-file tmp epoch-path)
      (set! ok? #t)
      (finally
        (unless ok?
          (with-catch %graceful-drain-checkpoint-record-fault-false!
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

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
  (unless (and (string? checkpoint-dir) (fx> (string-length checkpoint-dir) 0))
    (error "acquire-graceful-drain-coordinator!: expected non-empty checkpoint-dir string" checkpoint-dir))
  (dsc-ensure-dir! checkpoint-dir)
  (let* ((lpath (string-append checkpoint-dir "/.emmu-writer.lock"))
         (epath (string-append checkpoint-dir "/.emmu-fence-epoch")))
    (let-values (((st dev) (%gdc-try-acquire-lock! lpath)))
      (cond
       ((eq? st 'contended)
        (values #f 409
                `((error . "writer-lock-contended")
                  (lock-status . contended)
                  (lock-path . ,lpath))))
       ((not (eq? st 'ok))
        (values #f 500
                `((error . "writer-lock-io-error")
                  (lock-status . io-error)
                  (lock-path . ,lpath))))
       (else
        (let* ((prev-epoch (%read-committed-epoch epath))
               (next-epoch (+ prev-epoch 1))
               (pid        (let ((p (host-process-current-pid))) (if (> p 0) p 1)))
               (ddig       (graceful-drain-directory-digest checkpoint-dir)))
          (%write-committed-epoch! epath next-epoch)
          (values #t 200
                  (make-GracefulDrainCoordinator
                    (make-completion-fifo-gate 'emmu-graceful-drain)
                    checkpoint-dir lpath epath dev pid next-epoch ddig
                    'active 0 0 0 0 0 0 0 #f))))))))

(def (release-graceful-drain-coordinator! (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      (let ((fd (GracefulDrainCoordinator-lock-fd coord)))
        (when (%gdc-lock-active? fd)
          (%gdc-release-lock! fd)
          (set! (GracefulDrainCoordinator-lock-fd coord) #f))
        #t))))

(def (graceful-drain-allow-fenced-write? (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      (let* ((held? (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd coord)))
             (my-ep (GracefulDrainCoordinator-writer-fence-epoch coord))
             (cm-ep (%read-committed-epoch (GracefulDrainCoordinator-epoch-path coord))))
        (%gdc-allow-fenced-write-pure held? my-ep cm-ep)))))

(def (graceful-drain-admit-request!
       (coord : GracefulDrainCoordinator)
       is-new-start?
       req-fence-epoch: (req-ep 0))
  (%with-gdc-lock coord
    (lambda ()
      (let* ((st    (GracefulDrainCoordinator-drain-state coord))
             (held? (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd coord)))
             (my-ep (GracefulDrainCoordinator-writer-fence-epoch coord))
             (cm-ep (%read-committed-epoch (GracefulDrainCoordinator-epoch-path coord)))
             ;; Also guard against zombie epoch even if caller passed 0
             (eff-req (if (and (= req-ep 0) (> cm-ep my-ep)) cm-ep req-ep)))
        (let-values (((ok? code http)
                      (%gdc-admit-request-pure st held? my-ep is-new-start? eff-req)))
          (if ok?
            (begin
              (set! (GracefulDrainCoordinator-inflight-waves coord)
                    (+ (GracefulDrainCoordinator-inflight-waves coord) 1))
              (values #t 200 `((admission . ok)
                               (writer-fence-epoch . ,my-ep)
                               (drain-state . ,st))))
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
                                (drain-state . ,st))))))))))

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
                    (let* ((st    (GracefulDrainCoordinator-drain-state coord))
                           (held? (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd coord)))
                           (ep    (GracefulDrainCoordinator-writer-fence-epoch coord))
                           (inf   (GracefulDrainCoordinator-inflight-waves coord)))
                      (let-values (((ok? _ns http)
                                    (%gdc-step-fsm-pure st held? ep inf 0 0 'draining)))
                        (if ok?
                          (begin
                            (set! (GracefulDrainCoordinator-drain-state coord) 'draining)
                            (values #t 200 #f))
                          (values #f http
                                  `((error . "cannot-begin-drain")
                                    (drain-state . ,st))))))))))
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
              (let* ((st    (GracefulDrainCoordinator-drain-state coord))
                     (held? (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd coord)))
                     (ep    (GracefulDrainCoordinator-writer-fence-epoch coord))
                     (inf   (GracefulDrainCoordinator-inflight-waves coord)))
                (let-values (((ok1? _ns1 http1)
                              (%gdc-step-fsm-pure st held? ep inf rem-slots rem-handles 'sealed)))
                  (if (not ok1?)
                    (values #f http1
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
                           (seal-hex (graceful-drain-seal-ticket raw-ticket))
                           (signed-ticket
                            (make-GracefulHandoffTicket
                              (GracefulHandoffTicket-source-pid raw-ticket)
                              'sealed ep (+ ep 1) sealed-n quar-n
                              rem-slots rem-handles inf
                              (GracefulHandoffTicket-directory-digest raw-ticket)
                              mroot seal-hex)))
                      ;; Release POSIX kernel flock BEFORE transitioning SEALED -> STOPPED
                      (let ((fd (GracefulDrainCoordinator-lock-fd coord)))
                        (when (%gdc-lock-active? fd)
                          (%gdc-release-lock! fd)
                          (set! (GracefulDrainCoordinator-lock-fd coord) #f)))
                      (let-values (((ok2? _ns2 _h2)
                                    (%gdc-step-fsm-pure 'sealed #f ep inf rem-slots rem-handles 'stopped)))
                        (when ok2?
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
                                  (ticket . ,signed-ticket)))))))))))))))

(def (%verify-and-rehydrate-all-tenants! (target-store : DurableCheckpointStore))
  (let* ((dir     (DurableCheckpointStore-store-dir target-store))
         (entries (if (host-storage-file-exists? dir)
                    (with-catch %graceful-drain-checkpoint-record-fault-empty-list! (lambda () (host-storage-directory-files dir)))
                    '()))
         (seen    (make-hash-table))
         (verified 0)
         (quar-cnt 0)
         (rehyd-pairs '()))
    (for-each
      (lambda (fname)
        (let ((n (string-length fname)))
          (cond
           ((and (> n 10) (string-suffix? ".ckpt.prev" fname))
            (hash-put! seen (substring fname 0 (- n 10)) #t))
           ((and (> n 5) (string-suffix? ".ckpt" fname))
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
                    (set! verified (+ verified 1))
                    (let* ((entry (hash-get (DurableCheckpointStore-live-sessions target-store) sid))
                           (lrec  (if (and (pair? entry) (DurableCheckpointRecord? (car entry)))
                                    (car entry)
                                    probe)))
                      (when (DurableCheckpointRecord-quarantine-latched? lrec)
                        (set! quar-cnt (+ quar-cnt 1)))
                      (set! rehyd-pairs (cons (list sid lrec) rehyd-pairs))))))))))
      (hash-keys seen))
    (values verified (%compute-sessions-merkle-root rehyd-pairs) quar-cnt)))

;; Standby Daemon Handoff Acceptance:
;;   Requires target-coord holds the OS flock with target_fence_epoch > ticket.source_fence_epoch.
;;   Rehydrates Dual-Slot A/B directory across all tenants and verifies the signed ticket,
;;   recomputed sessions Merkle root, and quarantine count via Plane-1 FIPS 180-4 SHA-256.
(def (accept-graceful-handoff!
       (target-coord : GracefulDrainCoordinator)
       (target-store : DurableCheckpointStore)
       (ticket       : GracefulHandoffTicket))
  (let-values (((rehyd-n rehyd-mroot rehyd-quar) (%verify-and-rehydrate-all-tenants! target-store)))
    (%with-gdc-lock target-coord
      (lambda ()
        (let* ((held? (%gdc-lock-active? (GracefulDrainCoordinator-lock-fd target-coord)))
               (t-ep  (GracefulDrainCoordinator-writer-fence-epoch target-coord))
               (t-dig (GracefulDrainCoordinator-directory-digest target-coord)))
          (let-values (((ok? st http)
                        (graceful-drain-verify-ticket-pure
                          ticket held? t-ep t-dig rehyd-n
                          actual-merkle-root: rehyd-mroot
                          actual-quarantined-count: rehyd-quar)))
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
                          (rehydrated-count . ,rehyd-n)))))))))))

(def (graceful-drain-telemetry (coord : GracefulDrainCoordinator))
  (%with-gdc-lock coord
    (lambda ()
      `((caps . ,(graceful-drain-checkpoint-caps))
        (checkpoint-dir . ,(GracefulDrainCoordinator-checkpoint-dir coord))
        (lock-held? . ,(%gdc-lock-active? (GracefulDrainCoordinator-lock-fd coord)))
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
