;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature for ADR-0145 (purified in ADR-0153):
;;;   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
;;;   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
;;;   (Runtime.emmu +federated-quorum-reconciler).
;;;
;;; Architectural Guarantees (ADR-0153 Pure Scheme Boundary):
;;;   - 100% Pure Gerbil-Scheme: ZERO `csrc/ffi-*` imports, ZERO hand-written C,
;;;     ZERO bit-packed `uint64_t` shims, `:std/crypto/digest` SHA-256 sealing
;;;   - Thread-safe mutex-protected state for Gambit-Multicore multi-core serving

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode str-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-be!)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  ;; Capability discovery
  federated-quorum-reconciler-caps
  emmu-has-federated-quorum-reconciler?
  ;; Domain structures
  EvacuationPlanRecord
  EvacuationPlanRecord?
  make-EvacuationPlanRecord
  EvacuationPlanRecord-batch-id
  EvacuationPlanRecord-tenant-domain
  EvacuationPlanRecord-status
  EvacuationPlanRecord-assigned-count
  EvacuationPlanRecord-deferred-count
  EvacuationPlanRecord-assignments
  EvacuationPlanRecord-deferred-sessions
  SplitBrainResolutionRecord
  SplitBrainResolutionRecord?
  make-SplitBrainResolutionRecord
  SplitBrainResolutionRecord-session-id
  SplitBrainResolutionRecord-tenant-domain
  SplitBrainResolutionRecord-outcome
  SplitBrainResolutionRecord-winner-node-id
  SplitBrainResolutionRecord-winner-term
  SplitBrainResolutionRecord-winner-epoch
  SplitBrainResolutionRecord-quarantined?
  StreamReattachCheckpoint
  StreamReattachCheckpoint?
  make-StreamReattachCheckpoint
  StreamReattachCheckpoint-session-id
  StreamReattachCheckpoint-tenant-domain
  StreamReattachCheckpoint-node-id
  StreamReattachCheckpoint-quorum-term
  StreamReattachCheckpoint-fencing-epoch
  StreamReattachCheckpoint-min-retained-seq
  StreamReattachCheckpoint-head-seq
  StreamReattachCheckpoint-chunks
  FederatedQuorumReconciler
  FederatedQuorumReconciler?
  make-federated-quorum-reconciler
  ;; Core operations
  federated-reconciler-plan-evacuation!
  federated-reconciler-reconcile-split-brain!
  federated-reconciler-session-quarantined?
  federated-reconciler-clear-quarantine!
  federated-reconciler-register-stream!
  federated-reconciler-append-stream-chunk!
  federated-reconciler-compute-reattach-seal
  federated-reconciler-verify-reattach-seal
  federated-reconciler-validate-stream-reattach!
  federated-reconciler-telemetry
  federated-reconciler-plan-batch-evac-pure
  federated-reconciler-reconcile-split-brain-pure
  federated-reconciler-validate-stream-reattach-pure)

(def +fqr-caps-all+ 31)
(def +fqr-max-batch-sessions+ 64)
(def +fqr-max-peers+ 16)
(def +fqr-max-per-peer+ 64)
(def +fqr-max-chunk-seq+ #x3fffffff)
(def +fqr-reattach-domain+ (string->utf8 "KONTINUUM:FQR:REATTACH:V1:"))

(def (federated-quorum-reconciler-caps)
  +fqr-caps-all+)

(def (emmu-has-federated-quorum-reconciler?)
  (= (federated-quorum-reconciler-caps) +fqr-caps-all+))

(def (federated-reconciler-plan-batch-evac-pure
       td req-count total-n healthy-n draining-n open-n max-pp)
  (cond
   ((<= td 0)
    (values #f 403 'rejected 0 0 0))
   ((or (<= req-count 0) (> req-count +fqr-max-batch-sessions+))
    (values #f 400 'rejected 0 0 0))
   ((or (<= total-n 0) (> total-n +fqr-max-peers+)
        (<= max-pp 0) (> max-pp +fqr-max-per-peer+))
    (values #f 400 'rejected 0 0 0))
   ((or (< healthy-n 0) (< draining-n 0) (< open-n 0)
        (> healthy-n total-n) (> draining-n total-n) (> open-n total-n)
        (> (+ healthy-n draining-n open-n) total-n))
    (values #f 400 'rejected 0 0 0))
   ((= healthy-n 0)
    (values #f 503 'deferred-none 0 req-count 0))
   (else
    (let* ((total-cap (* healthy-n max-pp))
           (assigned  (min req-count total-cap))
           (deferred  (- req-count assigned)))
      (if (= assigned 0)
        (values #f 503 'deferred-none 0 req-count 0)
        (let ((per-peer-ceil (quotient (+ assigned (- healthy-n 1)) healthy-n)))
          (values #t 200 (if (= deferred 0) 'planned 'partial)
                  assigned deferred per-peer-ceil)))))))

(def (federated-reconciler-reconcile-split-brain-pure
       td ta ea pa tb eb pb digests-eq?)
  (cond
   ((<= td 0)
    (values #f 403 'rejected #f 0 0))
   ((or (< ta 0) (< ea 0) (< pa 0) (< tb 0) (< eb 0) (< pb 0)
        (> pa 3) (> pb 3) (and (= ta 0) (= tb 0)))
    (values #f 400 'rejected #f 0 0))
   ((> ta tb) (values #t 200 'select-a #f ta ea))
   ((> tb ta) (values #t 200 'select-b #f tb eb))
   ((> ea eb) (values #t 200 'select-a #f ta ea))
   ((> eb ea) (values #t 200 'select-b #f tb eb))
   ((and (= pa 2) (= pb 2))
    (if digests-eq?
      (values #t 200 'converged #f ta ea)
      (values #f 409 'quarantine #t ta ea)))
   ((or (and (= pa 2) (= pb 3)) (and (= pa 3) (= pb 2)))
    (values #f 409 'quarantine #t ta ea))
   ((= pa 2)
    (if (or (= pb 0) digests-eq?)
      (values #t 200 'select-a #f ta ea)
      (values #f 409 'quarantine #t ta ea)))
   ((= pb 2)
    (if (or (= pa 0) digests-eq?)
      (values #t 200 'select-b #f ta ea)
      (values #f 409 'quarantine #t ta ea)))
   ((and (= pa 1) (= pb 1))
    (if digests-eq?
      (values #t 200 'converged #f ta ea)
      (values #f 409 'quarantine #t ta ea)))
   ((and (= pa 3) (= pb 3)) (values #t 200 'converged #f ta ea))
   ((= pa 3)                (values #t 200 'select-a #f ta ea))
   ((= pb 3)                (values #t 200 'select-b #f ta ea))
   ((= pa 1)                (values #t 200 'select-a #f ta ea))
   ((= pb 1)                (values #t 200 'select-b #f ta ea))
   (else                    (values #t 200 'converged #f ta ea))))

(def (federated-reconciler-validate-stream-reattach-pure
       td expected-td seal-ok? quarantined?
       token-term cur-term token-epoch cur-epoch
       client-ack min-ret head-seq)
  (cond
   ((or (<= td 0) (<= expected-td 0) (not (= td expected-td)))
    (values #f 403 'rejected 0 0))
   ((not seal-ok?)
    (values #f 422 'bad-seal 0 0))
   (quarantined?
    (values #f 409 'quarantined 0 0))
   ((or (<= token-term 0) (<= cur-term 0) (< token-epoch 0) (< cur-epoch 0)
        (< client-ack 0) (< min-ret 0) (< head-seq 0)
        (> head-seq +fqr-max-chunk-seq+) (> min-ret head-seq))
    (values #f 400 'rejected 0 0))
   ((or (not (= token-term cur-term)) (not (= token-epoch cur-epoch)))
    (values #f 409 'stale-fence 0 0))
   ((or (> client-ack head-seq) (< client-ack min-ret))
    (values #f 409 'seq-conflict 0 0))
   (else
    (values #t 200 'granted (+ client-ack 1) (- head-seq client-ack)))))

(defstruct EvacuationPlanRecord
  (batch-id
   tenant-domain
   status
   assigned-count
   deferred-count
   assignments
   deferred-sessions)
  transparent: #t)

(defstruct SplitBrainResolutionRecord
  (session-id
   tenant-domain
   outcome
   winner-node-id
   winner-term
   winner-epoch
   quarantined?)
  transparent: #t)

(defstruct StreamReattachCheckpoint
  (session-id
   tenant-domain
   node-id
   quorum-term
   fencing-epoch
   min-retained-seq
   head-seq
   chunks)
  transparent: #t)

(defstruct FederatedQuorumReconciler
  (node-id
   mtx
   audit-controller
   evacuation-plans
   resolutions
   quarantined-sessions
   streams
   evac-planned-total
   evac-partial-total
   evac-rejected-total
   reconcile-resolved-total
   reconcile-quarantined-total
   reattach-granted-total
   reattach-rejected-total)
  transparent: #t)

(def (make-federated-quorum-reconciler
       node-id
       audit-controller: (audit-ctrl #f))
  (make-FederatedQuorumReconciler
   node-id
   (make-completion-fifo-gate 'emmu-federated-quorum-reconciler)
   audit-ctrl
   (make-hash-table)
   (make-hash-table)
   (make-hash-table)
   (make-hash-table)
   0 0 0 0 0 0 0))

(def (%fqr-with-lock rec thunk)
  (with-completion-fifo-gate (FederatedQuorumReconciler-mtx rec)
    (thunk)))

(def (%fqr-dedup-peer-ids xs)
  (let ((seen (make-hash-table)))
    (let loop ((rem xs) (acc '()))
      (if (null? rem)
        (reverse acc)
        (let ((p (car rem)))
          (if (and (string? p) (> (string-length p) 0) (not (hash-get seen p)))
            (begin
              (hash-put! seen p #t)
              (loop (cdr rem) (cons p acc)))
            (loop (cdr rem) acc)))))))

(def (%fqr-u8-ascii->string u8 n)
  (let ((s (make-string n)))
    (let loop ((i 0))
      (when (fx< i n)
        (string-set! s i (integer->char (u8vector-ref u8 i)))
        (loop (fx+ i 1))))
    s))

(def (%fqr-safe-u32 x)
  (if (and (exact-integer? x) (>= x 0) (<= x 4294967295))
    x
    0))

(def (%fqr-phase->code p)
  (cond
   ((or (eq? p 'idle) (equal? p "idle") (equal? p 0)) 0)
   ((or (eq? p 'prepared) (equal? p "prepared") (equal? p 1)) 1)
   ((or (eq? p 'committed) (equal? p "committed") (equal? p 2)) 2)
   ((or (eq? p 'aborted) (equal? p "aborted") (equal? p 3)) 3)
   (else 99)))

(def (%fqr-evac-code->sym code)
  (case code
    ((0) 'planned)
    ((1) 'partial)
    ((2) 'deferred-none)
    (else 'rejected)))

(def (%fqr-outcome-code->sym code)
  (case code
    ((0) 'select-a)
    ((1) 'select-b)
    ((2) 'converged)
    ((3) 'quarantine)
    (else 'rejected)))

(def (%fqr-reattach-code->sym code)
  (case code
    ((0) 'granted)
    ((1) 'stale-fence)
    ((2) 'seq-conflict)
    ((3) 'bad-seal)
    ((4) 'quarantined)
    (else 'rejected)))

(def (%fqr-audit! rec tenant-domain event-kind http-status detail)
  (let ((ctrl (FederatedQuorumReconciler-audit-controller rec)))
    (when (and ctrl (exact-integer? tenant-domain) (> tenant-domain 0))
      (append-emmu-audit-entry! ctrl tenant-domain event-kind http-status detail))))

(def (%fqr-take lst n)
  (let loop ((xs lst) (k n) (acc '()))
    (if (or (null? xs) (<= k 0))
      (reverse acc)
      (loop (cdr xs) (- k 1) (cons (car xs) acc)))))

(def (%fqr-drop lst n)
  (let loop ((xs lst) (k n))
    (if (or (null? xs) (<= k 0))
      xs
      (loop (cdr xs) (- k 1)))))

(def (%fqr-assign-round-robin sessions healthy-peer-ids max-per-peer)
  (let ((n-peers (length healthy-peer-ids)))
    (if (<= n-peers 0)
      '()
      (let ((vec (list->vector healthy-peer-ids))
            (counts (make-vector n-peers 0)))
        (let loop ((rem sessions) (cursor 0) (acc '()))
          (if (null? rem)
            (reverse acc)
            (let find ((tries 0) (idx (modulo cursor n-peers)))
              (cond
               ((>= tries n-peers)
                (reverse acc))
               ((< (vector-ref counts idx) max-per-peer)
                (vector-set! counts idx (+ (vector-ref counts idx) 1))
                (loop (cdr rem)
                      (modulo (+ idx 1) n-peers)
                      (cons (cons (car rem) (vector-ref vec idx)) acc)))
               (else
                (find (+ tries 1) (modulo (+ idx 1) n-peers)))))))))))

;; -------------------------------------------------------------------------
;; 1. Bounded Multi-Session Batch Quorum Evacuation Planner
;; -------------------------------------------------------------------------
;; Returns 6 values:
;;   (values admitted? http-status evac-status assignments deferred-sessions per-peer-ceiling)

(def (federated-reconciler-plan-evacuation!
       rec
       batch-id
       tenant-domain
       session-ids
       healthy-peer-ids
       total-peers: (total-peers #f)
       draining-peers: (draining-peers 0)
       open-circuit-peers: (open-circuit-peers 0)
       max-sessions-per-peer: (max-per-peer 8)
       source-draining?: (source-draining? #t))
  (let* ((td (%fqr-safe-u32 tenant-domain))
         (req-count (if (list? session-ids) (length session-ids) 0))
         (healthy-list (if (list? healthy-peer-ids) (%fqr-dedup-peer-ids healthy-peer-ids) '()))
         (healthy-n (length healthy-list))
         (draining-n (%fqr-safe-u32 draining-peers))
         (open-n (%fqr-safe-u32 open-circuit-peers))
         (total-n (if (exact-integer? total-peers)
                    (%fqr-safe-u32 total-peers)
                    (+ healthy-n draining-n open-n)))
         (max-pp (%fqr-safe-u32 max-per-peer)))
    (let-values (((admitted? http-status evac-status assigned-n deferred-n per-peer-ceil)
                  (federated-reconciler-plan-batch-evac-pure
                    td req-count total-n healthy-n draining-n open-n max-pp)))
      (let* ((to-assign (if (and admitted? (list? session-ids))
                          (%fqr-take session-ids assigned-n)
                          '()))
             (assignments (if admitted?
                            (%fqr-assign-round-robin to-assign healthy-list max-pp)
                            '()))
             (deferred-list (cond
                             ((not (list? session-ids)) '())
                             (admitted? (%fqr-drop session-ids (length assignments)))
                             (else session-ids))))
        (%fqr-with-lock rec
          (lambda ()
            (cond
             ((and admitted? (eq? evac-status 'planned))
              (set! (FederatedQuorumReconciler-evac-planned-total rec)
                    (+ (FederatedQuorumReconciler-evac-planned-total rec) 1)))
             ((and admitted? (eq? evac-status 'partial))
              (set! (FederatedQuorumReconciler-evac-partial-total rec)
                    (+ (FederatedQuorumReconciler-evac-partial-total rec) 1)))
             (else
              (set! (FederatedQuorumReconciler-evac-rejected-total rec)
                    (+ (FederatedQuorumReconciler-evac-rejected-total rec) 1))))
            (when (and (string? batch-id) (> (string-length batch-id) 0))
              (hash-put! (FederatedQuorumReconciler-evacuation-plans rec)
                         batch-id
                         (make-EvacuationPlanRecord
                          batch-id td evac-status
                          (length assignments) (length deferred-list)
                          assignments deferred-list)))))
        (%fqr-audit! rec td
                     (if admitted? 'drain-seal 'quota-reject)
                     http-status
                     (string-append "fqr-evac:" (if (string? batch-id) batch-id "anon")
                                    ":" (symbol->string evac-status)
                                    ":assigned=" (number->string (length assignments))
                                    ":deferred=" (number->string deferred-n)))
        (values admitted? http-status evac-status assignments deferred-list per-peer-ceil)))))

;; -------------------------------------------------------------------------
;; 2. Post-Partition Split-Brain Reconciliation
;; -------------------------------------------------------------------------
;; Returns 6 values:
;;   (values admitted? http-status outcome winner-node-id winner-term winner-epoch)

(def (federated-reconciler-reconcile-split-brain!
       rec
       session-id
       tenant-domain
       node-a-id term-a epoch-a phase-a digest-a
       node-b-id term-b epoch-b phase-b digest-b)
  (let* ((td (%fqr-safe-u32 tenant-domain))
         (ta (%fqr-safe-u32 term-a))
         (ea (%fqr-safe-u32 epoch-a))
         (pa (%fqr-phase->code phase-a))
         (tb (%fqr-safe-u32 term-b))
         (eb (%fqr-safe-u32 epoch-b))
         (pb (%fqr-phase->code phase-b))
         (digests-eq? (and (string? digest-a)
                           (string? digest-b)
                           (string=? digest-a digest-b))))
    (let-values (((admitted? http-status outcome quarantine? winner-term winner-epoch)
                  (federated-reconciler-reconcile-split-brain-pure
                    td ta ea pa tb eb pb digests-eq?)))
      (let ((winner-node (cond
                          ((eq? outcome 'select-a) node-a-id)
                          ((eq? outcome 'select-b) node-b-id)
                          ((eq? outcome 'converged) node-a-id)
                          (else ""))))
        (%fqr-with-lock rec
          (lambda ()
            (if quarantine?
              (begin
                (set! (FederatedQuorumReconciler-reconcile-quarantined-total rec)
                      (+ (FederatedQuorumReconciler-reconcile-quarantined-total rec) 1))
                (when (string? session-id)
                  (hash-put! (FederatedQuorumReconciler-quarantined-sessions rec) session-id #t)))
              (when admitted?
                (set! (FederatedQuorumReconciler-reconcile-resolved-total rec)
                      (+ (FederatedQuorumReconciler-reconcile-resolved-total rec) 1))))
            (when (and (string? session-id) (> (string-length session-id) 0))
              (hash-put! (FederatedQuorumReconciler-resolutions rec)
                         session-id
                         (make-SplitBrainResolutionRecord
                          session-id td outcome winner-node winner-term winner-epoch quarantine?)))))
        (%fqr-audit! rec td
                     (if quarantine? 'quota-reject 'operator-note)
                     http-status
                     (string-append "fqr-reconcile:" (if (string? session-id) session-id "anon")
                                    ":" (symbol->string outcome)))
        (values admitted? http-status outcome winner-node winner-term winner-epoch)))))

(def (federated-reconciler-session-quarantined? rec session-id)
  (%fqr-with-lock rec
    (lambda ()
      (and (hash-get (FederatedQuorumReconciler-quarantined-sessions rec) session-id) #t))))

(def (federated-reconciler-clear-quarantine! rec session-id)
  (%fqr-with-lock rec
    (lambda ()
      (hash-remove! (FederatedQuorumReconciler-quarantined-sessions rec) session-id)
      #t)))

;; -------------------------------------------------------------------------
;; 3. Live SSE Stream Transparent Re-Attach & FIPS 180-4 SHA-256 Sealing
;; -------------------------------------------------------------------------

(def (%fqr-put-be32! buf off v) (u8-put-u32-be! buf off v) buf)
(def (%fqr-ct-hex64=? a b)      (str-ct-equal? a b 64))

(def (federated-reconciler-compute-reattach-seal
       tenant-domain session-id target-node-id quorum-term fencing-epoch last-acked-seq)
  (let ((td (%fqr-safe-u32 tenant-domain))
        (qt (%fqr-safe-u32 quorum-term)))
    (if (or (= td 0) (= qt 0)
            (not (string? session-id)) (= (string-length session-id) 0)
            (not (string? target-node-id)) (= (string-length target-node-id) 0))
      ""
      (let* ((sid-u8 (string->utf8 session-id))
             (dst-u8 (string->utf8 target-node-id))
             (b-td   (%fqr-put-be32! (make-u8vector 4 0) 0 td))
             (b-slen (%fqr-put-be32! (make-u8vector 4 0) 0 (u8vector-length sid-u8)))
             (b-dlen (%fqr-put-be32! (make-u8vector 4 0) 0 (u8vector-length dst-u8)))
             (b-tail (make-u8vector 12 0)))
        (%fqr-put-be32! b-tail 0 qt)
        (%fqr-put-be32! b-tail 4 (%fqr-safe-u32 fencing-epoch))
        (%fqr-put-be32! b-tail 8 (%fqr-safe-u32 last-acked-seq))
        (hex-encode
          (host-crypto-sha256
            (u8vector-append +fqr-reattach-domain+ b-td b-slen sid-u8 b-dlen dst-u8 b-tail)))))))

(def (federated-reconciler-verify-reattach-seal
       tenant-domain session-id target-node-id quorum-term fencing-epoch last-acked-seq presented-hex)
  (and (string? presented-hex)
       (= (string-length presented-hex) 64)
       (%fqr-ct-hex64=?
         (federated-reconciler-compute-reattach-seal
           tenant-domain session-id target-node-id
           quorum-term fencing-epoch last-acked-seq)
         presented-hex)))

(def (federated-reconciler-register-stream!
       rec
       session-id
       tenant-domain
       quorum-term
       fencing-epoch
       min-retained-seq: (min-retained-seq 0)
       initial-chunks: (initial-chunks '()))
  (let* ((td (%fqr-safe-u32 tenant-domain))
         (qt (%fqr-safe-u32 quorum-term))
         (fe (%fqr-safe-u32 fencing-epoch))
         (mret (%fqr-safe-u32 min-retained-seq))
         (chunks (if (list? initial-chunks) initial-chunks '()))
         (head-seq (+ mret (length chunks))))
    (if (or (not (string? session-id)) (= (string-length session-id) 0)
            (= td 0) (= qt 0) (> head-seq +fqr-max-chunk-seq+))
      #f
      (%fqr-with-lock rec
        (lambda ()
          (let* ((tbl (FederatedQuorumReconciler-streams rec))
                 (prev (hash-get tbl session-id)))
            (if (and prev
                     (or (not (= (StreamReattachCheckpoint-tenant-domain prev) td))
                         (< qt (StreamReattachCheckpoint-quorum-term prev))
                         (and (= qt (StreamReattachCheckpoint-quorum-term prev))
                              (< fe (StreamReattachCheckpoint-fencing-epoch prev)))))
              #f
              (let* ((indexed
                      (let loop ((cs chunks) (s (+ mret 1)) (acc '()))
                        (if (null? cs)
                          (reverse acc)
                          (loop (cdr cs) (+ s 1) (cons (cons s (car cs)) acc)))))
                     (cp (make-StreamReattachCheckpoint
                          session-id
                          td
                          (FederatedQuorumReconciler-node-id rec)
                          qt
                          fe
                          mret
                          head-seq
                          indexed)))
                (hash-put! tbl session-id cp)
                cp))))))))

(def (federated-reconciler-append-stream-chunk! rec session-id chunk-text)
  (%fqr-with-lock rec
    (lambda ()
      (let ((cp (hash-get (FederatedQuorumReconciler-streams rec) session-id)))
        (if (or (not cp)
                (hash-get (FederatedQuorumReconciler-quarantined-sessions rec) session-id)
                (>= (StreamReattachCheckpoint-head-seq cp) +fqr-max-chunk-seq+))
          #f
          (let* ((next-seq (+ (StreamReattachCheckpoint-head-seq cp) 1))
                 (updated (append (StreamReattachCheckpoint-chunks cp)
                                  (list (cons next-seq chunk-text)))))
            (set! (StreamReattachCheckpoint-head-seq cp) next-seq)
            (set! (StreamReattachCheckpoint-chunks cp) updated)
            next-seq))))))

(def (%fqr-collect-replay-chunks chunks next-seq)
  (let loop ((xs chunks) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((entry (car xs)))
        (if (>= (car entry) next-seq)
          (loop (cdr xs) (cons entry acc))
          (loop (cdr xs) acc))))))

;; Returns 6 values:
;;   (values admitted? http-status reattach-status next-chunk-seq replay-count replay-chunks)
(def (federated-reconciler-validate-stream-reattach!
       rec
       session-id
       tenant-domain
       token-term
       token-epoch
       client-last-acked-seq
       presented-seal-hex)
  (let-values (((admitted? http-status status next-seq replay-count replay-chunks audit-td)
                (%fqr-with-lock rec
                  (lambda ()
                    (let ((cp (hash-get (FederatedQuorumReconciler-streams rec) session-id))
                          (td (%fqr-safe-u32 tenant-domain)))
                      (if (not cp)
                        (begin
                          (set! (FederatedQuorumReconciler-reattach-rejected-total rec)
                                (+ (FederatedQuorumReconciler-reattach-rejected-total rec) 1))
                          (values #f 404 'rejected 0 0 '() 0))
                        (let* ((expected-td (StreamReattachCheckpoint-tenant-domain cp))
                               (node-id (StreamReattachCheckpoint-node-id cp))
                               (cur-term (StreamReattachCheckpoint-quorum-term cp))
                               (cur-epoch (StreamReattachCheckpoint-fencing-epoch cp))
                               (min-ret (StreamReattachCheckpoint-min-retained-seq cp))
                               (head-seq (StreamReattachCheckpoint-head-seq cp))
                               (quarantined? (and (hash-get (FederatedQuorumReconciler-quarantined-sessions rec) session-id) #t))
                               (seal-ok? (federated-reconciler-verify-reattach-seal
                                          td session-id node-id token-term token-epoch client-last-acked-seq
                                          presented-seal-hex)))
                          (let-values (((admitted? http-status status next-seq replay-count)
                                        (federated-reconciler-validate-stream-reattach-pure
                                          td expected-td seal-ok? quarantined?
                                          (%fqr-safe-u32 token-term) cur-term
                                          (%fqr-safe-u32 token-epoch) cur-epoch
                                          (%fqr-safe-u32 client-last-acked-seq)
                                          min-ret head-seq)))
                            (let ((replay-chunks (if admitted?
                                                   (%fqr-collect-replay-chunks
                                                    (StreamReattachCheckpoint-chunks cp) next-seq)
                                                   '())))
                              (if admitted?
                                (set! (FederatedQuorumReconciler-reattach-granted-total rec)
                                      (+ (FederatedQuorumReconciler-reattach-granted-total rec) 1))
                                (set! (FederatedQuorumReconciler-reattach-rejected-total rec)
                                      (+ (FederatedQuorumReconciler-reattach-rejected-total rec) 1)))
                              (values admitted? http-status status next-seq replay-count replay-chunks expected-td))))))))))
    (when (> audit-td 0)
      (%fqr-audit! rec audit-td
                   (if admitted? 'quota-admit 'quota-reject)
                   http-status
                   (string-append "fqr-reattach:" session-id ":" (symbol->string status))))
    (values admitted? http-status status next-seq replay-count replay-chunks)))

(def (federated-reconciler-telemetry rec)
  (%fqr-with-lock rec
    (lambda ()
      (list (cons 'node_id (FederatedQuorumReconciler-node-id rec))
            (cons 'capabilities_mask (federated-quorum-reconciler-caps))
            (cons 'evacuation_plans_count (hash-length (FederatedQuorumReconciler-evacuation-plans rec)))
            (cons 'resolutions_count (hash-length (FederatedQuorumReconciler-resolutions rec)))
            (cons 'quarantined_sessions_count (hash-length (FederatedQuorumReconciler-quarantined-sessions rec)))
            (cons 'tracked_streams_count (hash-length (FederatedQuorumReconciler-streams rec)))
            (cons 'evac_planned_total (FederatedQuorumReconciler-evac-planned-total rec))
            (cons 'evac_partial_total (FederatedQuorumReconciler-evac-partial-total rec))
            (cons 'evac_rejected_total (FederatedQuorumReconciler-evac-rejected-total rec))
            (cons 'reconcile_resolved_total (FederatedQuorumReconciler-reconcile-resolved-total rec))
            (cons 'reconcile_quarantined_total (FederatedQuorumReconciler-reconcile-quarantined-total rec))
            (cons 'reattach_granted_total (FederatedQuorumReconciler-reattach-granted-total rec))
            (cons 'reattach_rejected_total (FederatedQuorumReconciler-reattach-rejected-total rec))))))
