;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Gerbil True-SMP Core (`compiler/graph-kv-bridge/epoch-core.ss`):
;;; Zero `:clan/poo` or `:gerbil-ascent` dependency so the exact same domain
;;; implementation compiles into BOTH:
;;;   1. Kontinuum's Yuanxu `Compiler.graph-kv-bridge` module (wrapped by
;;;      `epoch-router.ss` for direct Marlin POO record ingestion), AND
;;;   2. Kontinuum's true-SMP native `kontinuum-serve` HTTP/JSON gateway
;;;      (`server/http-gateway/graph-kv-bridge-routes.ss` -> `/v1/graph-kv/*`).

(import (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode))

(export compute-optimal-epoch-period
        (struct-out shared-org-epoch-coordinator)
        create-shared-org-epoch-coordinator
        coordinator-current-epoch
        coordinator-stats
        epoch-ingest-dispatch-alist!
        epoch-register-task!
        peer-cas-claim-task!
        peer-commit-task-done!
        epoch-compact-backbone!
        epoch-render-context
        (struct-out consultation-signals)
        receipt-alist->consultation-signals
        select-consultation-action
        (struct-out distilled-frontier-packet)
        build-distilled-frontier-packet-from-alist
        apply-frontier-feedback-writeback!
        peer-read-shared-feedback
        keepalive-beats-cold-write?
        (struct-out ttl-escalation-coalescer)
        create-ttl-escalation-coalescer
        ttl-coalescer-enqueue-or-flush!
        ttl-coalescer-keepalive-tick!
        ttl-coalescer-stats)

(def (with-lock mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

(def (alist-ref al key default)
  (let ((p (and (list? al) (assq key al))))
    (if p (cdr p) default)))

(def (digest-string s)
  (let ((txt (if (string? s)
               s
               (call-with-output-string "" (lambda (p) (write s p))))))
    (substring (hex-encode (sha256 (string->bytes txt))) 0 16)))

(def (value-byte-size x)
  (if (string? x)
    (string-length x)
    (string-length (call-with-output-string "" (lambda (p) (write x p))))))

;;; Exact discrete global optimum `R*` (`SharedOrgEpochAmortization.lean`,
;;; `theorem optimal_epoch_period_global`).
(def (compute-optimal-epoch-period (peers : :fixnum)
                                   (backbone-tokens : :fixnum)
                                   (delta-scope-tokens : :fixnum)
                                   (max-r : :fixnum := 1024))
  => :fixnum
  (when (or (<= peers 0) (< backbone-tokens 0) (< delta-scope-tokens 0) (<= max-r 0))
    (error "compute-optimal-epoch-period: invalid domain parameters"
           peers backbone-tokens delta-scope-tokens max-r))
  (let ((rate (* peers delta-scope-tokens))
        (two-p (* 2 backbone-tokens)))
    (cond
      ((<= rate 0) max-r)
      ((<= backbone-tokens rate) 1)
      (else
       (let lp ((r 1))
         (if (or (>= r max-r)
                 (<= two-p (* rate r (+ r 1))))
           r
           (lp (+ r 1))))))))

(defstruct org-task-slot
  ((task-id    :  :t)
   (claimed-by :- :t)
   (epoch      :- :fixnum)
   (done?      :- :boolean))
  transparent: #t
  final: #t)

(defstruct shared-org-epoch-coordinator
  ((mutex               :- :mutex)
   (context-id          :  :t)
   (epoch               :- :fixnum)
   (frozen-l0-l1        :- :string)
   (frozen-l0-l1-hash   :- :string)
   (delta-tail          :- :list)
   (tasks               :~ hash-table?)
   (m1-claims           :~ hash-table?)
   (advisory-findings   :- :list)
   (conflicts           :- :list)
   (compaction-count    :- :fixnum)
   (cas-claims-ok       :- :fixnum)
   (cas-claims-denied   :- :fixnum)
   (stale-commits-rej   :- :fixnum)
   (frontier-writebacks :- :fixnum)
   (peer-feedback-reads :- :fixnum))
  id: tao3k/kontinuum#shared-org-epoch-coordinator
  transparent: #t
  final: #t)

(def (create-shared-org-epoch-coordinator (context-id : :t := 'shared-org-context)
                                          (initial-l0-l1 : :string := ""))
  => shared-org-epoch-coordinator
  (make-shared-org-epoch-coordinator
    (make-mutex 'kontinuum-shared-org-epoch)
    context-id
    1
    initial-l0-l1
    (digest-string initial-l0-l1)
    '()
    (make-hash-table)
    (make-hash-table)
    '()
    '()
    0 0 0 0 0 0))

(def (coordinator-current-epoch (coord : shared-org-epoch-coordinator))
  => :fixnum
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex (lambda () c.epoch))))

(def (coordinator-stats (coord : shared-org-epoch-coordinator))
  => :list
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        `((context-id . ,c.context-id)
          (epoch . ,c.epoch)
          (frozen-l0-l1-bytes . ,(string-length c.frozen-l0-l1))
          (frozen-l0-l1-hash . ,c.frozen-l0-l1-hash)
          (delta-tail-count . ,(length c.delta-tail))
          (task-count . ,(hash-length c.tasks))
          (m1-claim-count . ,(hash-length c.m1-claims))
          (advisory-count . ,(length c.advisory-findings))
          (conflict-count . ,(length c.conflicts))
          (compactions . ,c.compaction-count)
          (cas-claims-ok . ,c.cas-claims-ok)
          (cas-claims-denied . ,c.cas-claims-denied)
          (stale-commits-rejected . ,c.stale-commits-rej)
          (frontier-writebacks . ,c.frontier-writebacks)
          (peer-feedback-reads . ,c.peer-feedback-reads))))))

(def (register-task-unlocked! (c :- shared-org-epoch-coordinator) task-id)
  (unless (hash-get c.tasks task-id)
    (hash-put! c.tasks task-id (make-org-task-slot task-id #f c.epoch #f))))

(def (epoch-register-task! (coord : shared-org-epoch-coordinator) task-id)
  => :fixnum
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (register-task-unlocked! c task-id)
        (let ((slot (hash-get c.tasks task-id)))
          (using (s slot :- org-task-slot) s.epoch))))))

(def (epoch-ingest-dispatch-alist! (coord : shared-org-epoch-coordinator)
                                   dispatch-alist
                                   (replace-backbone? : :boolean := #f))
  => :list
  (let* ((prog-org (alist-ref dispatch-alist 'progressive-org ""))
         (_ (unless (string? prog-org)
              (error "epoch-ingest-dispatch-alist!: progressive-org must be a string" prog-org)))
         (prog-str prog-org)
         (ready-tasks (alist-ref dispatch-alist 'ready-tasks '()))
         (_ (unless (list? ready-tasks)
              (error "epoch-ingest-dispatch-alist!: ready-tasks must be a list" ready-tasks)))
         (task-ids
          (map (lambda (t)
                 (let ((id (cond
                             ((or (string? t) (symbol? t) (fixnum? t)) t)
                             ((hash-table? t)
                              (or (hash-get t "property_id")
                                  (hash-get t "id")
                                  (hash-get t "title")))
                             ((list? t)
                              (or (alist-ref t 'property-id #f)
                                  (alist-ref t 'id #f)
                                  (alist-ref t 'title #f)))
                             (else #f))))
                   (unless id
                     (error "epoch-ingest-dispatch-alist!: task missing explicit identifier" t))
                   id))
               ready-tasks)))
    (using (c coord :- shared-org-epoch-coordinator)
      (with-lock c.mutex
        (lambda ()
          (if replace-backbone?
            (begin
              (set! c.epoch (fx+ c.epoch 1))
              (set! c.frozen-l0-l1 prog-str)
              (set! c.frozen-l0-l1-hash (digest-string prog-str))
              (set! c.delta-tail '())
              (set! c.compaction-count (fx+ c.compaction-count 1)))
            (set! c.delta-tail
                  (cons `((epoch . ,c.epoch)
                          (digest . ,(digest-string prog-str))
                          (bytes . ,(string-length prog-str))
                          (payload . ,prog-str))
                        c.delta-tail)))
          (for-each (lambda (tid) (register-task-unlocked! c tid)) task-ids)
          `((epoch . ,c.epoch)
            (frozen-l0-l1-hash . ,c.frozen-l0-l1-hash)
            (delta-tail-count . ,(length c.delta-tail))
            (registered-tasks . ,task-ids)))))))

(def (peer-cas-claim-task! (coord : shared-org-epoch-coordinator)
                           task-id
                           peer-id
                           (expected-epoch : :fixnum))
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (let ((slot (hash-get c.tasks task-id)))
          (if (not slot)
            (begin
              (set! c.cas-claims-denied (fx+ c.cas-claims-denied 1))
              (vector #f -1 #f))
            (using (s slot :- org-task-slot)
              (if (and (not s.claimed-by)
                       (not s.done?)
                       (fx= s.epoch expected-epoch))
                (begin
                  (set! s.claimed-by peer-id)
                  (set! s.epoch (fx+ s.epoch 1))
                  (set! c.cas-claims-ok (fx+ c.cas-claims-ok 1))
                  (vector #t s.epoch peer-id))
                (begin
                  (set! c.cas-claims-denied (fx+ c.cas-claims-denied 1))
                  (vector #f s.epoch s.claimed-by))))))))))

(def (peer-commit-task-done! (coord : shared-org-epoch-coordinator)
                             task-id
                             peer-id
                             (held-epoch : :fixnum))
  => :boolean
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (let ((slot (hash-get c.tasks task-id)))
          (if (not slot)
            (begin
              (set! c.stale-commits-rej (fx+ c.stale-commits-rej 1))
              #f)
            (using (s slot :- org-task-slot)
              (if (and (equal? s.claimed-by peer-id)
                       (not s.done?)
                       (fx= s.epoch held-epoch))
                (begin
                  (set! s.done? #t)
                  (set! s.epoch (fx+ s.epoch 1))
                  #t)
                (begin
                  (set! c.stale-commits-rej (fx+ c.stale-commits-rej 1))
                  #f)))))))))

(def (epoch-compact-backbone! (coord : shared-org-epoch-coordinator)
                              (new-l0-l1 : :string))
  => :list
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (set! c.epoch (fx+ c.epoch 1))
        (set! c.frozen-l0-l1 new-l0-l1)
        (set! c.frozen-l0-l1-hash (digest-string new-l0-l1))
        (set! c.delta-tail '())
        (set! c.compaction-count (fx+ c.compaction-count 1))
        `((epoch . ,c.epoch)
          (frozen-l0-l1-hash . ,c.frozen-l0-l1-hash)
          (compactions . ,c.compaction-count))))))

;;; Prefix-stable chronological context renderer (Phase 9):
;;; Composes the immutable `frozen-l0-l1` backbone followed by append-only
;;; chronological L2/L3 `delta-tail` entries (`(reverse c.delta-tail)`),
;;; guaranteeing 100% byte-for-byte prefix invariance on `frozen-l0-l1` and
;;; earlier deltas for dense-causal 0-ULP COW KV reuse until compaction at R*.
(def (epoch-render-context (coord : shared-org-epoch-coordinator))
  => :list
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (let* ((ordered (reverse c.delta-tail))
               (delta-str
                (if (null? ordered)
                  ""
                  (let loop ((xs ordered)
                             (parts (list "\n\n* AUTHORITATIVE EPOCH DELTA TAIL (SUPERSEDES EARLIER L0/L1 MODULE ENTRIES)\n")))
                    (if (null? xs)
                      (apply string-append (reverse parts))
                      (let ((pay (alist-ref (car xs) 'payload "")))
                        (loop (cdr xs)
                              (cons "\n" (cons (if (string? pay) pay "") parts)))))))))
          `((epoch . ,c.epoch)
            (frozen-l0-l1-hash . ,c.frozen-l0-l1-hash)
            (delta-tail-count . ,(length ordered))
            (frozen-prefix-bytes . ,(u8vector-length (string->bytes c.frozen-l0-l1)))
            (delta-tail-bytes . ,(u8vector-length (string->bytes delta-str)))
            (rendered-context . ,(string-append c.frozen-l0-l1 delta-str))))))))

(defstruct consultation-signals
  ((capability               : :symbol)
   (requires-repo-context?   : :boolean)
   (m1-converged?            : :boolean)
   (de01-clean?              : :boolean)
   (unique-deduction?        : :boolean)
   (epistemic-conflict?      : :boolean)
   (active-defeater?         : :boolean)
   (open-frontiers-nonempty? : :boolean)
   (competing-worlds?        : :boolean)
   (distilled-packet-ready?  : :boolean))
  id: tao3k/kontinuum#consultation-signals
  transparent: #t
  final: #t)

(def (frontier-capability? (cap : :symbol))
  => :boolean
  (and (memq cap '(world-knowledge deep-code-audit adversarial-red-team)) #t))

(def (evidence-hazard? (sig : consultation-signals))
  => :boolean
  (using (s sig :- consultation-signals)
    (or s.epistemic-conflict?
        s.active-defeater?
        s.open-frontiers-nonempty?
        s.competing-worlds?)))

(def (receipt-alist->consultation-signals
       reconcile-alist
       (capability : :symbol := 'structural-local)
       (requires-repo-context? : :boolean := #t)
       (distilled-packet-ready? : :boolean := #t)
       (evidence-vec #f)
       (defeaters '()))
  => consultation-signals
  (let* ((conflicts (alist-ref reconcile-alist 'conflicts '()))
         (neg-expansions (alist-ref reconcile-alist 'neg-expansions '()))
         (reusable (alist-ref reconcile-alist 'reusable-claims '()))
         (invalidated (alist-ref reconcile-alist 'invalidated-claims '()))
         (vec-ok? (and (vector? evidence-vec)
                       (>= (vector-length evidence-vec) 9)
                       (eq? (vector-ref evidence-vec 0) 'evidence-receipt)))
         (vec-total-m1 (if vec-ok? (vector-ref evidence-vec 2) 0))
         (vec-ambig (if vec-ok? (vector-length (vector-ref evidence-vec 4)) 0))
         (vec-conflicts (if vec-ok? (vector-ref evidence-vec 5) 0))
         (vec-open-frontiers (if vec-ok? (vector-length (vector-ref evidence-vec 7)) 0))
         (vec-status (if vec-ok? (vector-ref evidence-vec 8) 'unknown))
         (epistemic-conflict?
          (or (pair? conflicts)
              (> vec-conflicts 0)
              (eq? vec-status 'epistemic-conflict)))
         (active-defeater? (pair? defeaters))
         (open-frontiers? (> vec-open-frontiers 0))
         (competing-worlds?
          (or (> vec-ambig 0)
              (eq? vec-status 'competing-worlds)))
         (de01-clean? (null? neg-expansions))
         (m1-converged?
          (and (or (pair? reusable) (> vec-total-m1 0))
               (null? invalidated)
               (not open-frontiers?)
               (not epistemic-conflict?)))
         (unique-deduction?
          (and (not competing-worlds?)
               (or (not vec-ok?)
                   (eq? vec-status 'unknown)
                   (memq vec-status '(unique-deduction converged-evidence))))))
    (make-consultation-signals
      capability
      requires-repo-context?
      (and m1-converged? #t)
      (and de01-clean? #t)
      (and unique-deduction? #t)
      (and epistemic-conflict? #t)
      (and active-defeater? #t)
      (and open-frontiers? #t)
      (and competing-worlds? #t)
      distilled-packet-ready?)))

(def (select-consultation-action (sig : consultation-signals))
  => :symbol
  (using (s sig :- consultation-signals)
    (cond
      ((and (eq? s.capability 'world-knowledge)
            (not s.requires-repo-context?))
       'consult-frontier)
      ((or (evidence-hazard? s)
           (frontier-capability? s.capability))
       (if s.distilled-packet-ready?
         'consult-frontier
         'local-accumulate))
      ((and s.m1-converged? s.de01-clean? s.unique-deduction?)
       'bypass-m1)
      (else
       'local-accumulate))))

(defstruct distilled-frontier-packet
  ((context-id      : :t)
   (consult-epoch   : :fixnum)
   (capability      : :symbol)
   (backbone-hash   : :string)
   (m1-citations    : :list)
   (conflicts       : :list)
   (open-frontiers  : :list)
   (focus-slices    : :list)
   (raw-bytes       : :fixnum)
   (distilled-bytes : :fixnum))
  id: tao3k/kontinuum#distilled-frontier-packet
  transparent: #t
  final: #t)

(def (build-distilled-frontier-packet-from-alist (coord : shared-org-epoch-coordinator)
                                                 reconcile-alist
                                                 (capability : :symbol)
                                                 (focus-slices : :list := '())
                                                 (raw-bytes-override : :fixnum := 0)
                                                 (open-frontiers : :list := '()))
  => distilled-frontier-packet
  (let* ((reusable (alist-ref reconcile-alist 'reusable-claims '()))
         (conflicts (alist-ref reconcile-alist 'conflicts '())))
    (using (c coord :- shared-org-epoch-coordinator)
      (with-lock c.mutex
        (lambda ()
          (let* ((backbone-bytes (string-length c.frozen-l0-l1))
                 (delta-bytes
                  (let lp ((ds c.delta-tail) (acc 0))
                    (if (null? ds)
                      acc
                      (lp (cdr ds) (+ acc (or (cdr (assq 'bytes (car ds))) 0))))))
                 (raw-bytes (if (> raw-bytes-override 0)
                              raw-bytes-override
                              (+ backbone-bytes delta-bytes)))
                 (dist-bytes
                  (+ (value-byte-size reusable)
                     (value-byte-size conflicts)
                     (value-byte-size open-frontiers)
                     (value-byte-size focus-slices))))
            (make-distilled-frontier-packet
              c.context-id
              c.epoch
              capability
              c.frozen-l0-l1-hash
              reusable
              conflicts
              open-frontiers
              focus-slices
              raw-bytes
              dist-bytes)))))))

(def (claim-domain-key claim-kind target-key)
  (string-append (if (symbol? claim-kind) (symbol->string claim-kind) claim-kind)
                 "::"
                 (if (string? target-key)
                   target-key
                   (call-with-output-string "" (lambda (p) (write target-key p))))))

(def (apply-frontier-feedback-writeback! (coord : shared-org-epoch-coordinator)
                                         (consult-epoch : :fixnum)
                                         finding-id
                                         (claim-kind : :symbol)
                                         target-key
                                         value
                                         (oracle-verified? : :boolean := #f)
                                         (provider : :symbol := 'frontier))
  => :symbol
  (let ((dkey (claim-domain-key claim-kind target-key)))
    (using (c coord :- shared-org-epoch-coordinator)
      (with-lock c.mutex
        (lambda ()
          (set! c.frontier-writebacks (fx+ c.frontier-writebacks 1))
          (cond
            ((not (fx= consult-epoch c.epoch))
             'rejected-stale-epoch)
            (else
             (let* ((existing (hash-get c.m1-claims dkey))
                    (existing-val (and existing (cdr (assq 'value existing))))
                    (contradicts? (and existing (not (equal? existing-val value)))))
               (cond
                 (contradicts?
                  (set! c.conflicts
                        (cons `((finding-id . ,finding-id)
                                (domain-key . ,dkey)
                                (existing-m1 . ,existing-val)
                                (frontier-value . ,value)
                                (provider . ,provider)
                                (epoch . ,c.epoch))
                              c.conflicts))
                  'epistemic-conflict)
                 (oracle-verified?
                  (hash-put! c.m1-claims
                             dkey
                             `((finding-id . ,finding-id)
                               (claim-kind . ,claim-kind)
                               (target-key . ,target-key)
                               (value . ,value)
                               (tier . M1-verified)
                               (provider . ,provider)
                               (epoch . ,c.epoch)))
                  'm1-verified-promoted)
                 (else
                  (set! c.advisory-findings
                        (cons `((finding-id . ,finding-id)
                                (claim-kind . ,claim-kind)
                                (target-key . ,target-key)
                                (value . ,value)
                                (tier . M2-frontier-advisory)
                                (provider . ,provider)
                                (epoch . ,c.epoch))
                              c.advisory-findings))
                  'm2-frontier-advisory))))))))))

(def (peer-read-shared-feedback (coord : shared-org-epoch-coordinator))
  => :list
  (using (c coord :- shared-org-epoch-coordinator)
    (with-lock c.mutex
      (lambda ()
        (set! c.peer-feedback-reads (fx+ c.peer-feedback-reads 1))
        (let ((m1-list '()))
          (hash-for-each (lambda (_k v) (set! m1-list (cons v m1-list)))
                         c.m1-claims)
          `((epoch . ,c.epoch)
            (frozen-l0-l1-hash . ,c.frozen-l0-l1-hash)
            (m1-claims . ,m1-list)
            (advisory-findings . ,c.advisory-findings)
            (conflicts . ,c.conflicts)))))))

;; ============================================================================
;; 3. Scenario A: Closed-API Prompt-Cache TTL Window Coalescer & Keepalive
;;    (`StructuralSemanticRouter.lean`: `keepalive_beats_cold_write_iff`,
;;     `batch_coalescing_saves_exact`; `structural_semantic_router.qnt`)
;; ============================================================================

;;; Exact Lean threshold (`keepalive_beats_cold_write_iff`):
;;; Sending `k` keepalive pings of unit cost `c-ping` to prevent `m` cold
;;; TTL-expired writes strictly saves money iff `k * c-ping < m * (c-cold - c-warm)`.
(def (keepalive-beats-cold-write? (k : :fixnum)
                                  (m : :fixnum)
                                  (c-ping : :fixnum)
                                  (c-warm : :fixnum)
                                  (c-cold : :fixnum))
  => :boolean
  (and (> c-cold c-warm)
       (< (* k c-ping) (* m (- c-cold c-warm)))))

(defstruct ttl-escalation-coalescer
  ((mutex              :- :mutex)
   (ttl-ms             :  :fixnum)
   (batch-target       :  :fixnum)
   (max-wait-ms        :  :fixnum)
   (keepalive-lead-ms  :  :fixnum)
   (cache-expires-at   :- :fixnum)
   (oldest-queued-at   :- :fixnum) ; -1 when empty
   (pending            :- :list)   ; reverse-order list of (req-id . payload)
   (cold-writes        :- :fixnum)
   (warm-hits          :- :fixnum)
   (keepalive-pings    :- :fixnum))
  id: tao3k/kontinuum#ttl-escalation-coalescer
  transparent: #t
  final: #t)

(def (create-ttl-escalation-coalescer (ttl-ms : :fixnum := 300000)
                                      (batch-target : :fixnum := 3)
                                      (max-wait-ms : :fixnum := 15000)
                                      (keepalive-lead-ms : :fixnum := 30000))
  => ttl-escalation-coalescer
  (when (or (<= ttl-ms 0) (<= batch-target 0) (< max-wait-ms 0) (< keepalive-lead-ms 0))
    (error "create-ttl-escalation-coalescer: invalid timing/batch contract"
           ttl-ms batch-target max-wait-ms keepalive-lead-ms))
  (make-ttl-escalation-coalescer
    (make-mutex 'kontinuum-ttl-coalescer)
    ttl-ms
    batch-target
    max-wait-ms
    keepalive-lead-ms
    0 -1 '() 0 0 0))

;;; Enqueue a Scenario-A frontier escalation or flush immediately according to
;;; `GraphKvEpochAndRouter::TtlWindowAction`:
;;;   - If closed-API prefix cache is currently warm (`now-ms < cache-expires-at`):
;;;     flush immediately as warm hit(s) and extend TTL window.
;;;   - Else if `urgent?` OR pending count >= `batch-target` OR oldest age >= `max-wait-ms`:
;;;     flush entire batch together as 1 cold write + (n - 1) warm hits!
;;;   - Else: hold in `pending` (`action = 'enqueue-wait`) to avoid sparse TTL trap.
(def (ttl-coalescer-enqueue-or-flush! (coal : ttl-escalation-coalescer)
                                      req-id
                                      payload
                                      (now-ms : :fixnum)
                                      (urgent? : :boolean := #f))
  => :list
  (using (t coal :- ttl-escalation-coalescer)
    (with-lock t.mutex
      (lambda ()
        (when (null? t.pending)
          (set! t.oldest-queued-at now-ms))
        (set! t.pending (cons (cons req-id payload) t.pending))
        (let* ((n (length t.pending))
               (warm? (< now-ms t.cache-expires-at))
               (oldest-age (if (>= t.oldest-queued-at 0) (- now-ms t.oldest-queued-at) 0)))
          (cond
            (warm?
             (let ((flushed (reverse t.pending)))
               (set! t.pending '())
               (set! t.oldest-queued-at -1)
               (set! t.warm-hits (+ t.warm-hits n))
               (set! t.cache-expires-at (+ now-ms t.ttl-ms))
               `((action . flush-warm-hit)
                 (flushed-count . ,n)
                 (flushed-ids . ,(map car flushed))
                 (cold-writes-added . 0)
                 (warm-hits-added . ,n)
                 (cache-expires-at . ,t.cache-expires-at))))
            ((or urgent?
                 (>= n t.batch-target)
                 (>= oldest-age t.max-wait-ms))
             (let ((flushed (reverse t.pending)))
               (set! t.pending '())
               (set! t.oldest-queued-at -1)
               (set! t.cold-writes (+ t.cold-writes 1))
               (set! t.warm-hits (+ t.warm-hits (- n 1)))
               (set! t.cache-expires-at (+ now-ms t.ttl-ms))
               `((action . flush-cold-window)
                 (flushed-count . ,n)
                 (flushed-ids . ,(map car flushed))
                 (cold-writes-added . 1)
                 (warm-hits-added . ,(- n 1))
                 (cache-expires-at . ,t.cache-expires-at))))
            (else
             `((action . enqueue-wait)
               (flushed-count . 0)
               (flushed-ids . ())
               (pending-count . ,n)
               (cache-expires-at . ,t.cache-expires-at)))))))))

;;; Emit a closed-API prompt-cache keepalive ping ONLY when cache is within
;;; `keepalive-lead-ms` of expiry AND `keepalive-beats-cold-write?` holds!
(def (ttl-coalescer-keepalive-tick! (coal : ttl-escalation-coalescer)
                                    (now-ms : :fixnum)
                                    (expected-calls : :fixnum)
                                    (c-ping : :fixnum)
                                    (c-warm : :fixnum)
                                    (c-cold : :fixnum))
  => :list
  (using (t coal :- ttl-escalation-coalescer)
    (with-lock t.mutex
      (lambda ()
        (let* ((rem (- t.cache-expires-at now-ms))
               (near-expiry? (and (> rem 0) (<= rem t.keepalive-lead-ms)))
               (profitable? (keepalive-beats-cold-write? 1 expected-calls c-ping c-warm c-cold)))
          (if (and near-expiry? profitable?)
            (begin
              (set! t.keepalive-pings (+ t.keepalive-pings 1))
              (set! t.cache-expires-at (+ now-ms t.ttl-ms))
              `((action . send-keepalive)
                (keepalive-pings . ,t.keepalive-pings)
                (cache-expires-at . ,t.cache-expires-at)))
            `((action . noop)
              (keepalive-pings . ,t.keepalive-pings)
              (cache-expires-at . ,t.cache-expires-at))))))))

(def (ttl-coalescer-stats (coal : ttl-escalation-coalescer))
  => :list
  (using (t coal :- ttl-escalation-coalescer)
    (with-lock t.mutex
      (lambda ()
        `((ttl-ms . ,t.ttl-ms)
          (batch-target . ,t.batch-target)
          (max-wait-ms . ,t.max-wait-ms)
          (pending-count . ,(length t.pending))
          (cold-writes . ,t.cold-writes)
          (warm-hits . ,t.warm-hits)
          (keepalive-pings . ,t.keepalive-pings)
          (cache-expires-at . ,t.cache-expires-at))))))
