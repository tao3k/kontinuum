;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Cluster Rollout, Drain & Snapshot Topology Governance Cross-Oracle
;;; (`runtime/emmu-kv/features/ascent-governance/cluster.ss`).
;;;
;;; ZERO C/FFI imports (`C == 0`). Compiles and lock-free-caches two strictly
;;; stratified `:gerbil-ascent/program/api` Datalog fixpoint kernels:
;;;   1. Cluster Rollout & Drain Admission Kernel (`ascent-verify-cluster-rollout-drain`):
;;;      - Classifies unavailable backends (`draining`, `drained`, `quarantined`,
;;;        `sleeping`) and derives strictly `eligible_node` via stratified negation.
;;;      - Proves last-healthy-node preservation (`drain_alt_eligible`,
;;;        `drain_last_healthy_blocked`, `drain_admitted`) so a draining,
;;;        drained, sleeping, or quarantined peer can NEVER satisfy the
;;;        alternative-healthy-peer requirement during drain.
;;;      - Proves rollout safety (`same_node_rollout`, `baseline_missing`,
;;;        `candidate_missing`, `candidate_ineligible`, `concurrent_conflict`,
;;;        `rollout_blocked`, `rollout_admitted`).
;;;   2. Cluster State Snapshot Topology Kernel (`ascent-verify-cluster-snapshot`):
;;;      - Verifies backend index uniqueness (`dup_backend_err`), zero orphan
;;;        sticky-affinity owners (`orphan_owner`), zero orphan or self-targeted
;;;        progressing rollout references (`rollout_same_err`,
;;;        `rollout_baseline_orphan`, `rollout_candidate_orphan`), valid canary
;;;        weight bounds (`weight_err`), and valid monotonic rollout steps
;;;        (`step_err`) BEFORE any router state mutation.
;;;   3. Shared Zero-Allocation HTTP Path-Traversal Guard (`cluster-safe-fs-path?`)
;;;      and PID + Atomic-Sequence Atomic File Writer (`cluster-write-atomic-file!`,
;;;      `cluster-write-atomic-ab!`) with zero pre-delete race windows and
;;;      `finally` orphan temp-file cleanup.

(import :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        :std/sync/atomic)

(def *ascent-governance-cluster-fault-count* (make-atomic-fxbox 0))
(def (ascent-governance-cluster-fault-count) (atomic-fxbox-ref *ascent-governance-cluster-fault-count* (memory-order acquire)))
(def (reset-ascent-governance-cluster-fault-count!) (atomic-fxbox-set! *ascent-governance-cluster-fault-count* 0 (memory-order release)) (void))
(def (%ascent-governance-cluster-record-fault-zero! _e) (atomic-fxbox-fetch-add! *ascent-governance-cluster-fault-count* 1 (memory-order relaxed)) 0)
(def (%ascent-governance-cluster-record-fault-false! _e) (atomic-fxbox-fetch-add! *ascent-governance-cluster-fault-count* 1 (memory-order relaxed)) #f)

(export ascent-verify-cluster-rollout-drain
        ascent-verify-cluster-snapshot
        cluster-safe-fs-path?
        cluster-write-atomic-file!
        cluster-write-atomic-ab!
        ascent-governance-cluster-fault-count reset-ascent-governance-cluster-fault-count!)

;; ============================================================================
;; 1. Compiled Stratified Datalog Kernel: Rollout & Drain Admission
;; ============================================================================
(def (%make-cluster-rollout-drain-program)
  (relational-program
    ;; Base EDB relations
    (relation flag_token (f) '())
    (relation backend (n) '())
    (relation healthy_node (n) '())
    (relation draining_node (n) '())
    (relation drained_node (n) '())
    (relation quarantined_node (n) '())
    (relation sleeping_node (n) '())
    (relation distinct_pair (a b) '())
    (relation rollout_pair (b c) '())
    (relation same_node_rollout (b) '())
    (relation concurrent_rollout (f) '())
    (relation drain_target (t) '())

    ;; Derived IDB relations (semi-naive fixpoint + stratified negation)
    (relation unavailable_node (n))
    (relation eligible_node (n))
    (relation baseline_missing (b))
    (relation candidate_missing (c))
    (relation candidate_ineligible (c))
    (relation drain_target_missing (t))
    (relation drain_alt_eligible (t))
    (relation drain_last_healthy_blocked (t))
    (relation rollout_blocked (f))
    (relation rollout_admitted (b c))
    (relation drain_admitted (t))

    ;; Stratum 0: aggregate unavailable nodes
    (rule (unavailable_node ?n)
      (draining_node ?n))
    (rule (unavailable_node ?n)
      (drained_node ?n))
    (rule (unavailable_node ?n)
      (quarantined_node ?n))
    (rule (unavailable_node ?n)
      (sleeping_node ?n))

    ;; Stratum 1: strictly eligible healthy nodes & missing/ineligible checks
    (rule (eligible_node ?n)
      (backend ?n)
      (healthy_node ?n)
      (not (unavailable_node ?n)))

    (rule (baseline_missing ?b)
      (rollout_pair ?b ?c)
      (not (backend ?b)))

    (rule (candidate_missing ?c)
      (rollout_pair ?b ?c)
      (not (backend ?c)))

    (rule (candidate_ineligible ?c)
      (rollout_pair ?b ?c)
      (not (eligible_node ?c)))

    (rule (drain_target_missing ?t)
      (drain_target ?t)
      (not (backend ?t)))

    (rule (drain_alt_eligible ?t)
      (drain_target ?t)
      (eligible_node ?p)
      (distinct_pair ?t ?p))

    ;; Stratum 2: drain last-healthy guard & rollout block aggregation
    (rule (drain_last_healthy_blocked ?t)
      (drain_target ?t)
      (not (drain_alt_eligible ?t)))

    (rule (rollout_blocked ?f)
      (flag_token ?f)
      (same_node_rollout ?b))
    (rule (rollout_blocked ?f)
      (flag_token ?f)
      (baseline_missing ?b))
    (rule (rollout_blocked ?f)
      (flag_token ?f)
      (candidate_missing ?c))
    (rule (rollout_blocked ?f)
      (flag_token ?f)
      (candidate_ineligible ?c))
    (rule (rollout_blocked ?f)
      (flag_token ?f)
      (concurrent_rollout ?f))

    ;; Stratum 3: final admission verdicts
    (rule (rollout_admitted ?b ?c)
      (rollout_pair ?b ?c)
      (backend ?b)
      (eligible_node ?c)
      (flag_token ?f)
      (not (rollout_blocked ?f)))

    (rule (drain_admitted ?t)
      (drain_target ?t)
      (backend ?t)
      (not (drain_last_healthy_blocked ?t)))

    (limits 4096 32768 131072)))

;; ============================================================================
;; 2. Compiled Stratified Datalog Kernel: Snapshot Topology Integrity
;; ============================================================================
(def (%make-cluster-snapshot-program)
  (relational-program
    ;; Base EDB relations
    (relation flag_token (f) '())
    (relation snap_backend (n) '())
    (relation snap_dup_backend (n) '())
    (relation snap_owner (k n) '())
    (relation snap_rollout (b c) '())
    (relation snap_rollout_same (b) '())
    (relation snap_bad_weight (f) '())
    (relation snap_bad_step (f) '())
    (relation snap_empty_backends (f) '())

    ;; Derived IDB relations
    (relation orphan_owner (k n))
    (relation rollout_baseline_orphan (b))
    (relation rollout_candidate_orphan (c))
    (relation snapshot_invalid (f))
    (relation snapshot_admitted (f))

    ;; Stratum 1: orphan sticky-owner and progressing rollout checks
    (rule (orphan_owner ?k ?n)
      (snap_owner ?k ?n)
      (not (snap_backend ?n)))

    (rule (rollout_baseline_orphan ?b)
      (snap_rollout ?b ?c)
      (not (snap_backend ?b)))

    (rule (rollout_candidate_orphan ?c)
      (snap_rollout ?b ?c)
      (not (snap_backend ?c)))

    ;; Stratum 2: aggregate snapshot violations
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (snap_empty_backends ?f))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (snap_dup_backend ?n))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (orphan_owner ?k ?n))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (snap_rollout_same ?b))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (rollout_baseline_orphan ?b))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (rollout_candidate_orphan ?c))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (snap_bad_weight ?f))
    (rule (snapshot_invalid ?f)
      (flag_token ?f)
      (snap_bad_step ?f))

    ;; Stratum 3: snapshot admission
    (rule (snapshot_admitted ?f)
      (flag_token ?f)
      (not (snapshot_invalid ?f)))

    (limits 4096 32768 131072)))

;; Wait-free acquire/release compiled program singletons
(def %rollout-drain-prog-cell (create-serving-singleton-cell 'kont-ascent-cluster-rollout-drain 0))
(def %snapshot-prog-cell      (create-serving-singleton-cell 'kont-ascent-cluster-snapshot 0))

(def (%get-rollout-drain-program)
  (mesh-program-singleton-get-or-compile!
    %rollout-drain-prog-cell
    %make-cluster-rollout-drain-program))

(def (%get-snapshot-program)
  (mesh-program-singleton-get-or-compile!
    %snapshot-prog-cell
    %make-cluster-snapshot-program))

(def (%dedup-exact-ints xs)
  (let ((seen (make-hash-table)))
    (let lp ((rest (if (list? xs) xs '())) (out '()))
      (if (null? rest)
        (reverse out)
        (let ((v (car rest)))
          (if (and (exact-integer? v) (not (hash-get seen v)))
            (begin
              (hash-put! seen v #t)
              (lp (cdr rest) (cons v out)))
            (lp (cdr rest) out)))))))

(def (%rows->col0 rows)
  (map car rows))

;; ============================================================================
;; 3. Public Ascent Oracle Entry Points
;; ============================================================================

;; Evaluate cluster rollout and/or drain admission using `:gerbil-ascent`.
;; All node IDs are exact backend indices (`bidx`).
;; Keyword parameters:
;;   backends:           list of exact backend indices
;;   healthy:            list of healthy backend indices
;;   draining:           list of currently draining backend indices
;;   drained:            list of already drained backend indices
;;   quarantined:        list of quarantined backend indices
;;   sleeping:           list of sleeping backend indices
;;   rollout-pair:       #f or (cons baseline-idx candidate-idx)
;;   concurrent-rollout?: #t if another rollout is already progressing
;;   drain-target:       #f or target-idx
(def (ascent-verify-cluster-rollout-drain
       backends:            (p-backends '())
       healthy:             (p-healthy '())
       draining:            (p-draining '())
       drained:             (p-drained '())
       quarantined:         (p-quarantined '())
       sleeping:            (p-sleeping '())
       rollout-pair:        (p-rollout-pair #f)
       concurrent-rollout?: (p-concurrent? #f)
       drain-target:        (p-drain-target #f))
  (let* ((prog ( %get-rollout-drain-program))
         (bs   (%dedup-exact-ints p-backends))
         (hs   (%dedup-exact-ints p-healthy))
         (drs  (%dedup-exact-ints p-draining))
         (dds  (%dedup-exact-ints p-drained))
         (qs   (%dedup-exact-ints p-quarantined))
         (sls  (%dedup-exact-ints p-sleeping))
         (sess (relational-open-program-session prog))
         (e-dist '())
         (e-ro   '())
         (e-same '())
         (e-conc (if p-concurrent? '((1)) '()))
         (e-drt  (if (exact-integer? p-drain-target) (list (list p-drain-target)) '())))
    (let ((universe (%dedup-exact-ints
                      (if (exact-integer? p-drain-target)
                        (cons p-drain-target bs)
                        bs))))
      (for-each
        (lambda (a)
          (for-each
            (lambda (b)
              (unless (= a b)
                (set! e-dist (cons (list a b) e-dist))))
            universe))
        universe))
    (when (and (pair? p-rollout-pair)
               (exact-integer? (car p-rollout-pair))
               (exact-integer? (cdr p-rollout-pair)))
      (let ((b (car p-rollout-pair))
            (c (cdr p-rollout-pair)))
        (set! e-ro (list (list b c)))
        (when (= b c)
          (set! e-same (list (list b))))))
    (relational-program-transaction!
      sess
      `((flag_token         . ((1)))
        (backend            . ,(map list bs))
        (healthy_node       . ,(map list hs))
        (draining_node      . ,(map list drs))
        (drained_node       . ,(map list dds))
        (quarantined_node   . ,(map list qs))
        (sleeping_node      . ,(map list sls))
        (distinct_pair      . ,e-dist)
        (rollout_pair       . ,e-ro)
        (same_node_rollout  . ,e-same)
        (concurrent_rollout . ,e-conc)
        (drain_target       . ,e-drt)))
    (let* ((res       (relational-program-session-run sess))
           (elig      (%rows->col0 (relational-program-query res 'eligible_node)))
           (unavail   (%rows->col0 (relational-program-query res 'unavailable_node)))
           (ro-adm    (relational-program-query res 'rollout_admitted))
           (ro-blk    (relational-program-query res 'rollout_blocked))
           (dr-adm    (%rows->col0 (relational-program-query res 'drain_admitted)))
           (dr-last   (%rows->col0 (relational-program-query res 'drain_last_healthy_blocked)))
           (dr-miss   (%rows->col0 (relational-program-query res 'drain_target_missing)))
           (same-ro   (%rows->col0 (relational-program-query res 'same_node_rollout)))
           (b-miss    (%rows->col0 (relational-program-query res 'baseline_missing)))
           (c-miss    (%rows->col0 (relational-program-query res 'candidate_missing)))
           (c-inelig  (%rows->col0 (relational-program-query res 'candidate_ineligible)))
           (ro-ok?    (or (not p-rollout-pair) (and (pair? ro-adm) (null? ro-blk))))
           (dr-ok?    (or (not (exact-integer? p-drain-target))
                          (and (pair? dr-adm) (null? dr-last) (null? dr-miss)))))
      `((ok                         . ,(and ro-ok? dr-ok?))
        (engine                     . ascent-stratified-datalog)
        (eligible-nodes             . ,elig)
        (unavailable-nodes          . ,unavail)
        (rollout-admitted           . ,(pair? ro-adm))
        (rollout-blocked            . ,(pair? ro-blk))
        (same-node-rollout          . ,(pair? same-ro))
        (baseline-missing           . ,(pair? b-miss))
        (candidate-missing          . ,(pair? c-miss))
        (candidate-ineligible       . ,(pair? c-inelig))
        (concurrent-conflict        . ,(and p-concurrent? #t))
        (drain-admitted             . ,(pair? dr-adm))
        (drain-last-healthy-blocked . ,(pair? dr-last))
        (drain-target-missing       . ,(pair? dr-miss))))))

;; Evaluate cluster snapshot topology integrity using `:gerbil-ascent` BEFORE
;; mutating any live router state.
;; Keyword parameters:
;;   backend-ids:       list of exact non-negative backend indices (raw, may contain dups)
;;   owner-pairs:       list of (cons key-str bidx)
;;   rollout-active?:   #t when rollout phase == "progressing"
;;   rollout-baseline:  integer baseline idx (when rollout-active?)
;;   rollout-candidate: integer candidate idx (when rollout-active?)
;;   canary-weight:     integer canary weight percent
;;   rollout-steps:     list of integer canary step percentages
(def (ascent-verify-cluster-snapshot
       backend-ids:       (p-backend-ids '())
       owner-pairs:       (p-owner-pairs '())
       rollout-active?:   (p-ro-active? #f)
       rollout-baseline:  (p-ro-base -1)
       rollout-candidate: (p-ro-cand -1)
       canary-weight:     (p-weight 0)
       rollout-steps:     (p-steps '()))
  (let* ((prog ( %get-snapshot-program))
         (sess (relational-open-program-session prog))
         (seen (make-hash-table))
         (dups '())
         (bad-weight? (not (and (exact-integer? p-weight)
                                (>= p-weight 0)
                                (<= p-weight 100))))
         (bad-step?
           (if (null? p-steps)
             #f
             (or (not (list? p-steps))
                 (> (length p-steps) 16)
                 (let lp ((xs p-steps) (prev 0))
                   (if (null? xs)
                     #f
                     (let ((w (car xs)))
                        (if (and (exact-integer? w) (>= w 1) (<= w 100) (> w prev))
                          (lp (cdr xs) w)
                          #t)))))))
         (e-bs    '())
         (e-dups  '())
         (e-empty '())
         (e-owns  '())
         (own-id->key (make-hash-table))
         (next-own-id 1)
         (e-ro    '())
         (e-rsame '()))
    (if (or (not (list? p-backend-ids)) (null? p-backend-ids))
      (set! e-empty '((1)))
      (for-each
        (lambda (idx)
          (cond
           ((or (not (exact-integer? idx)) (< idx 0))
            (set! dups (cons idx dups))
            (set! e-dups (cons (list -1) e-dups)))
           ((hash-get seen idx)
            (set! dups (cons idx dups))
            (set! e-dups (cons (list idx) e-dups)))
           (else
            (hash-put! seen idx #t)
            (set! e-bs (cons (list idx) e-bs)))))
        p-backend-ids))
    (for-each
      (lambda (kv)
        (when (pair? kv)
          (let ((k (car kv))
                (bidx (cdr kv))
                (oid next-own-id))
            (set! next-own-id (fx+ next-own-id 1))
            (if (and (string? k) (> (string-length k) 0) (exact-integer? bidx))
              (begin
                (hash-put! own-id->key oid k)
                (set! e-owns (cons (list oid bidx) e-owns)))
              (begin
                (hash-put! own-id->key oid "__invalid__")
                (set! e-owns (cons (list oid -1) e-owns)))))))
      (if (list? p-owner-pairs) p-owner-pairs '()))
    (when p-ro-active?
      (let ((b (if (exact-integer? p-ro-base) p-ro-base -1))
            (c (if (exact-integer? p-ro-cand) p-ro-cand -1)))
        (set! e-ro (list (list b c)))
        (when (= b c)
          (set! e-rsame (list (list b))))))
    (relational-program-transaction!
      sess
      `((flag_token          . ((1)))
        (snap_backend        . ,e-bs)
        (snap_dup_backend    . ,e-dups)
        (snap_owner          . ,e-owns)
        (snap_rollout        . ,e-ro)
        (snap_rollout_same   . ,e-rsame)
        (snap_bad_weight     . ,(if bad-weight? '((1)) '()))
        (snap_bad_step       . ,(if bad-step? '((1)) '()))
        (snap_empty_backends . ,e-empty)))
    (let* ((res       (relational-program-session-run sess))
           (admitted  (relational-program-query res 'snapshot_admitted))
           (invalid   (relational-program-query res 'snapshot_invalid))
           (orphans   (map (lambda (row)
                             (list (or (hash-get own-id->key (car row)) "") (cadr row)))
                           (relational-program-query res 'orphan_owner)))
           (b-orph    (%rows->col0 (relational-program-query res 'rollout_baseline_orphan)))
           (c-orph    (%rows->col0 (relational-program-query res 'rollout_candidate_orphan)))
           (ro-same   (%rows->col0 (relational-program-query res 'snap_rollout_same)))
           (dup-rows  (%rows->col0 (relational-program-query res 'snap_dup_backend)))
           (empty-b   (relational-program-query res 'snap_empty_backends)))
      `((ok               . ,(and (pair? admitted) (null? invalid)))
        (engine           . ascent-stratified-datalog)
        (empty-backends   . ,(pair? empty-b))
        (dup-backends     . ,dup-rows)
        (orphan-owners    . ,orphans)
        (rollout-orphans  . ,(append b-orph c-orph))
        (rollout-same     . ,(pair? ro-same))
        (weight-invalid   . ,bad-weight?)
        (step-invalid     . ,bad-step?)))))

;; ============================================================================
;; 4. Zero-Allocation HTTP Path-Traversal Guard & Atomic PID+Seq Persistence
;; ============================================================================

;; Reject non-strings, empty strings, NUL/control bytes (< 32 or 127),
;; backslashes (`\`), and any `..` path segment without allocating substrings.
(def (cluster-safe-fs-path? p)
  (and (string? p)
       (let ((n (string-length p)))
         (and (fx> n 0)
              (let lp ((i 0) (seg 0))
                (if (fx>= i n)
                  (not (and (fx= (fx- n seg) 2)
                            (char=? (string-ref p seg) #\.)
                            (char=? (string-ref p (fx+ seg 1)) #\.)))
                  (let* ((c  (string-ref p i))
                         (cp (char->integer c)))
                    (cond
                     ((or (fx< cp 32) (fx= cp 127) (char=? c #\\)) #f)
                     ((char=? c #\/)
                      (and (not (and (fx= (fx- i seg) 2)
                                     (char=? (string-ref p seg) #\.)
                                     (char=? (string-ref p (fx+ seg 1)) #\.)))
                           (lp (fx+ i 1) (fx+ i 1))))
                     (else (lp (fx+ i 1) seg))))))))))

(def %atomic-fs-seq (create-mesh-atomic-seq 'kont-cluster-atomic-fs 0))

(def (%next-atomic-tmp-path path tag)
  (let ((seq (mesh-atomic-seq-next! %atomic-fs-seq))
        (pid (with-exception-catcher %ascent-governance-cluster-record-fault-zero! (lambda () (host-process-current-pid)))))
    (string-append path "." tag "." (number->string pid) "." (number->string seq) ".tmp")))

(def (%cleanup-tmp-silent! tmp)
  (with-exception-catcher %ascent-governance-cluster-record-fault-false!
    (lambda ()
      (when (host-storage-file-exists? tmp)
        (host-storage-delete-file tmp)))))

;; Write `text` atomically to `dst-path` via PID+seq unique temp file + POSIX
;; atomic `rename-file` (ZERO pre-delete gap, `finally` orphan temp cleanup).
(def (cluster-write-atomic-file! dst-path text (tag "at"))
  (let ((tmp (%next-atomic-tmp-path dst-path tag)))
    (try
      (begin
        (host-storage-call-with-output-file tmp
          (lambda (p)
            (display text p)
            (force-output p)))
        (host-storage-rename-file tmp dst-path)
        (string-length text))
      (finally
        (%cleanup-tmp-silent! tmp)))))

;; Atomic A/B write: if `keep-backup?` and `dst-path` exists, atomically copies
;; current `dst-path` into `<dst-path>.prev` via its own PID+seq temp file FIRST
;; (leaving `dst-path` untouched on disk throughout!), then atomically replaces
;; `dst-path` via POSIX `rename-file`. ZERO crash-gap where `dst-path` disappears.
(def (cluster-write-atomic-ab! dst-path text keep-backup? (tag "ss"))
  (let* ((bak-path (string-append dst-path ".prev"))
         (had-prev (host-storage-file-exists? dst-path))
         (bak-made #f))
    (when (and keep-backup? had-prev)
      (let ((prev-raw (with-exception-catcher %ascent-governance-cluster-record-fault-false!
                        (lambda ()
                          (host-storage-call-with-input-file dst-path
                            (lambda (p) (read-line p #f)))))))
        (when (and (string? prev-raw) (> (string-length prev-raw) 0))
          (cluster-write-atomic-file! bak-path prev-raw (string-append tag "b"))
          (set! bak-made (host-storage-file-exists? bak-path)))))
    (cluster-write-atomic-file! dst-path text tag)
    bak-made))
