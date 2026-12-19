;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adaptive Anti-Entropy Trace-JIT Mesh Supervisor with Bounded Exponential
;;; Peer Backoff & Automatic Partition Self-Healing.
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/trace-jit-anti-entropy-supervisor
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/persistent-cps-mimo/TraceJitMeshAndActuatorSafety.lean` (`tao3k/lean-poo`)
;;;   - Quint:  `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt` (`[NEG 14]`)
;;;
;;; Architectural Properties:
;;;   - Single Source of Truth: delegates live concurrent TCP fetching and Byzantine
;;;     CRC32C/replay/FNV-63/model-fp/min-k verification directly to
;;;     `byzantine-gossip-peer-reconcile-trace-jit-ring!`.
;;;   - Strictly ZERO raw OS mutexes (uses `completion-fifo-gate` for brief state
;;;     snapshots/commits; NEVER holds the gate across network I/O).
;;;   - Strictly bounded fan-out (`<= +trace-jit-reconcile-max-peers+`), strictly
;;;     bounded exponential backoff (`<= max-backoff-ms`), immediate self-healing
;;;     reset on recovery, and zero silent error swallowing.
;;;   - Strictly ZERO C/FFI imports, ZERO new CLI flags or environment variables.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
                 tl-parse-json tl-to-json)
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ rc-opt-exact-int)
        "trace-jit-gossip-wire.ss"
        "byzantine-gossip-peer-client.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +anti-entropy-default-base-backoff-ms+
  +anti-entropy-default-max-backoff-ms+
  anti-entropy-backoff-ms
  (struct-out anti-entropy-peer-slot)
  (struct-out trace-jit-anti-entropy-supervisor)
  create-trace-jit-anti-entropy-supervisor
  default-trace-jit-anti-entropy-supervisor
  reset-default-trace-jit-anti-entropy-supervisor!
  trace-jit-anti-entropy-add-peer!
  trace-jit-anti-entropy-register-peers!
  trace-jit-anti-entropy-remove-peer!
  trace-jit-anti-entropy-tick!
  trace-jit-anti-entropy-status
  dispatch-trace-jit-anti-entropy-route)

(def +anti-entropy-default-base-backoff-ms+ 250)
(def +anti-entropy-default-max-backoff-ms+  8000)

(def (%now-ms) => :integer
  (:- (inexact->exact (floor (* (host-clock-now-s) 1000.0))) :integer))

(def (%peer-key (host : :string) (port : :fixnum)) => :string
  (string-append host ":" (number->string port)))

;; Bounded exponential backoff in milliseconds matching Lean 4 `antiEntropyBackoffMs` (Theorem 40):
;;   `0` when `consecutive-failures <= 0`, else `min(max-ms, base-ms * 2^(consecutive-failures - 1))`.
(def (anti-entropy-backoff-ms
       (base-ms : :fixnum)
       (max-ms : :fixnum)
       (consecutive-failures : :fixnum)) => :fixnum
  (cond
    ((fx<= consecutive-failures 0) 0)
    ((fx<= max-ms 0) 0)
    ((fx<= base-ms 0) 0)
    (else
     (let* ((shift (fxmin (fx- consecutive-failures 1) 20))
            (raw   (* base-ms (arithmetic-shift 1 shift))))
       (if (>= raw max-ms) max-ms (:- raw :fixnum))))))

(defstruct anti-entropy-peer-slot
  ((host                 : :string)
   (port                 : :fixnum)
   (consecutive-failures : :fixnum)
   (next-eligible-ms     : :integer)
   (last-backoff-ms      : :fixnum)
   (total-probes         : :fixnum)
   (total-admitted       : :fixnum)
   (total-errors         : :fixnum)
   (total-self-heals     : :fixnum)
   (last-http-status     : :fixnum)
   (last-error           : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#anti-entropy-peer-slot)

(defstruct trace-jit-anti-entropy-supervisor
  (gate
   peers-ht
   peer-order
   trace-jit-opt
   replay-window-opt
   (base-backoff-ms       : :fixnum)
   (max-backoff-ms        : :fixnum)
   (timeout-sec           : :flonum)
   (ticks-run             : :fixnum)
   (total-admitted        : :fixnum)
   (total-errors          : :fixnum)
   (total-self-heals      : :fixnum)
   (total-skipped-backoff : :fixnum)
   (last-tick-ms          : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#trace-jit-anti-entropy-supervisor)

(def (%validate-peer-endpoint! (host : :string) (port : :fixnum)) => :void
  (when (or (fx<= (string-length host) 0)
            (fx> (string-length host) 255)
            (fx< port 1)
            (fx> port 65535))
    (error "trace-jit-anti-entropy: invalid peer endpoint" host port))
  (void))

(def (create-trace-jit-anti-entropy-supervisor
       peers: (initial-peers '())
       trace-jit-opt: (jit-opt #f)
       replay-window-opt: (rw-opt #f)
       base-backoff-ms: (base-ms : :fixnum := +anti-entropy-default-base-backoff-ms+)
       max-backoff-ms: (max-ms : :fixnum := +anti-entropy-default-max-backoff-ms+)
       timeout-sec: (timeout-sec : :real := +byzantine-gossip-peer-default-timeout-sec+))
  => trace-jit-anti-entropy-supervisor
  (when (or (fx<= base-ms 0) (fx< max-ms base-ms))
    (error "trace-jit-anti-entropy: invalid backoff bounds" base-ms max-ms))
  (when (or (<= timeout-sec 0.0) (> timeout-sec +trace-jit-reconcile-max-timeout-sec+))
    (error "trace-jit-anti-entropy: invalid timeout-sec" timeout-sec))
  (let ((sup (make-trace-jit-anti-entropy-supervisor
               (make-completion-fifo-gate 'trace-jit-anti-entropy-supervisor)
               (make-hash-table)
               '()
               jit-opt
               rw-opt
               base-ms
               max-ms
               (exact->inexact timeout-sec)
               0 0 0 0 0 0)))
    (for-each
      (lambda (p)
        (trace-jit-anti-entropy-add-peer! sup (:- (car p) :string) (:- (cdr p) :fixnum)))
      initial-peers)
    sup))

;; Add `(host . port)` to the supervised ring (idempotent; enforces max-peers cap).
;; Returns `#t` if newly added or already present, `#f` if ring is at capacity.
(def (trace-jit-anti-entropy-add-peer!
       (sup : trace-jit-anti-entropy-supervisor)
       (host : :string)
       (port : :fixnum)) => :boolean
  (%validate-peer-endpoint! host port)
  (using (s sup :- trace-jit-anti-entropy-supervisor)
    (let ((key (%peer-key host port)))
      (with-completion-fifo-gate s.gate
        (cond
          ((hash-key? s.peers-ht key) #t)
          ((fx>= (length s.peer-order) +trace-jit-reconcile-max-peers+) #f)
          (else
           (hash-put! s.peers-ht key
                      (make-anti-entropy-peer-slot host port 0 0 0 0 0 0 0 0 ""))
           (set! s.peer-order (append s.peer-order (list key)))
           #t))))))

(def (trace-jit-anti-entropy-remove-peer!
       (sup : trace-jit-anti-entropy-supervisor)
       (host : :string)
       (port : :fixnum)) => :boolean
  (using (s sup :- trace-jit-anti-entropy-supervisor)
    (let ((key (%peer-key host port)))
      (with-completion-fifo-gate s.gate
        (if (not (hash-key? s.peers-ht key))
          #f
          (begin
            (hash-remove! s.peers-ht key)
            (set! s.peer-order
                  (let lp ((xs s.peer-order) (acc '()))
                    (cond
                      ((null? xs) (reverse acc))
                      ((string=? (car xs) key) (lp (cdr xs) acc))
                      (else (lp (cdr xs) (cons (car xs) acc))))))
            #t))))))

;; Execute one deterministic adaptive anti-entropy tick across all due peers.
;; Skips peers still within their bounded exponential backoff window (`now-ms < next-eligible-ms`)
;; without starving healthy peers, invokes `byzantine-gossip-peer-reconcile-trace-jit-ring!`
;; OUTSIDE the `completion-fifo-gate`, then atomically commits per-peer backoff/self-heal state.
(def (trace-jit-anti-entropy-tick!
       (sup : trace-jit-anti-entropy-supervisor)
       now-ms: (now-ms-opt #f))
  (using (s sup :- trace-jit-anti-entropy-supervisor)
    (let ((now-ms (if (exact-integer? now-ms-opt) now-ms-opt (%now-ms))))
      ;; Snapshot due vs cooled-down peers briefly under the gate
      (let-values (((total-cnt due-peers skipped-cnt jit-opt rw-opt to-sec)
                    (with-completion-fifo-gate s.gate
                      (let lp ((keys s.peer-order) (due '()) (sk 0))
                        (if (null? keys)
                          (values (length s.peer-order)
                                  (reverse due)
                                  sk
                                  s.trace-jit-opt
                                  s.replay-window-opt
                                  s.timeout-sec)
                          (let ((slot (hash-get s.peers-ht (car keys))))
                            (if (anti-entropy-peer-slot? slot)
                              (using (p slot :- anti-entropy-peer-slot)
                                (if (>= now-ms p.next-eligible-ms)
                                  (lp (cdr keys) (cons (cons p.host p.port) due) sk)
                                  (lp (cdr keys) due (fx+ sk 1))))
                              (lp (cdr keys) due sk))))))))
        ;; Execute concurrent TCP reconciliation strictly OUTSIDE the gate
        (let-values (((all-ok? ring-rep)
                      (if (null? due-peers)
                        (values #t
                                (hash ("ok" #t)
                                      ("peers_total" 0)
                                      ("peers_healthy" 0)
                                      ("peers_failed" 0)
                                      ("processed" 0)
                                      ("admitted" 0)
                                      ("replays" 0)
                                      ("rejected" 0)
                                      ("malformed" 0)
                                      ("peer_errors" '())
                                      ("peer_reports" '())))
                        (byzantine-gossip-peer-reconcile-trace-jit-ring!
                          due-peers
                          trace-jit-opt: jit-opt
                          replay-window-opt: rw-opt
                          timeout-sec: to-sec))))
          ;; Commit per-peer bounded backoff / self-healing state under gate
          (let ((peer-reps (or (hash-get ring-rep "peer_reports") '()))
                (err-by-key (make-hash-table)))
            (for-each
              (lambda (er)
                (when (hash-table? er)
                  (let ((h (hash-get er "host"))
                        (p (hash-get er "port")))
                    (when (and (string? h) (fixnum? p))
                      (hash-put! err-by-key (%peer-key h p)
                                 (or (hash-get er "error") "peer-reconcile-failed"))))))
              (or (hash-get ring-rep "peer_errors") '()))
            (let ((heals-now
                    (with-completion-fifo-gate s.gate
                      (set! s.ticks-run (fx+ s.ticks-run 1))
                      (set! s.last-tick-ms now-ms)
                      (set! s.total-skipped-backoff (fx+ s.total-skipped-backoff skipped-cnt))
                      (let lp ((rs peer-reps) (heals 0))
                        (if (null? rs)
                          heals
                          (let* ((pr (car rs))
                                 (h  (and (hash-table? pr) (hash-get pr "host")))
                                 (pt (and (hash-table? pr) (hash-get pr "port")))
                                 (slot (and (string? h) (fixnum? pt)
                                            (hash-get s.peers-ht (%peer-key h pt)))))
                            (if (not (anti-entropy-peer-slot? slot))
                              (lp (cdr rs) heals)
                              (using (p slot :- anti-entropy-peer-slot)
                                (set! p.total-probes (fx+ p.total-probes 1))
                                (if (eq? (hash-get pr "ok") #t)
                                  (let ((was-failing? (fx> p.consecutive-failures 0))
                                        (adm (:- (or (hash-get pr "admitted") 0) :fixnum)))
                                    (set! p.consecutive-failures 0)
                                    (set! p.last-backoff-ms 0)
                                    (set! p.next-eligible-ms now-ms)
                                    (set! p.total-admitted (fx+ p.total-admitted adm))
                                    (set! p.last-http-status 200)
                                    (set! p.last-error "")
                                    (set! s.total-admitted (fx+ s.total-admitted adm))
                                    (if was-failing?
                                      (begin
                                        (set! p.total-self-heals (fx+ p.total-self-heals 1))
                                        (set! s.total-self-heals (fx+ s.total-self-heals 1))
                                        (lp (cdr rs) (fx+ heals 1)))
                                      (lp (cdr rs) heals)))
                                  (let* ((next-fails (fx+ p.consecutive-failures 1))
                                         (bo (anti-entropy-backoff-ms s.base-backoff-ms s.max-backoff-ms next-fails))
                                         (sc (or (hash-get pr "http_status") 0))
                                         (em (or (hash-get err-by-key (%peer-key h pt))
                                                 "peer-trace-jit-fetch-failed")))
                                    (set! p.consecutive-failures next-fails)
                                    (set! p.last-backoff-ms bo)
                                    (set! p.next-eligible-ms (+ now-ms bo))
                                    (set! p.total-errors (fx+ p.total-errors 1))
                                    (set! p.last-http-status (if (fixnum? sc) sc 0))
                                    (set! p.last-error (if (string? em) em ""))
                                    (set! s.total-errors (fx+ s.total-errors 1))
                                    (lp (cdr rs) heals)))))))))))
              (values all-ok?
                      (hash ("ok"                    all-ok?)
                            ("now_ms"                now-ms)
                            ("peers_total"           total-cnt)
                            ("peers_due"             (length due-peers))
                            ("peers_skipped_backoff" skipped-cnt)
                            ("peers_healthy"         (hash-get ring-rep "peers_healthy"))
                            ("peers_failed"          (hash-get ring-rep "peers_failed"))
                            ("processed"             (hash-get ring-rep "processed"))
                            ("admitted"              (hash-get ring-rep "admitted"))
                            ("replays"               (hash-get ring-rep "replays"))
                            ("rejected"              (hash-get ring-rep "rejected"))
                            ("malformed"             (hash-get ring-rep "malformed"))
                            ("self_heals_this_tick"  heals-now)
                            ("peer_errors"           (hash-get ring-rep "peer_errors"))
                            ("peer_reports"          peer-reps))))))))))

;; Read-only snapshot of adaptive anti-entropy supervisor state (JSON-serializable).
(def (trace-jit-anti-entropy-status (sup : trace-jit-anti-entropy-supervisor))
  (using (s sup :- trace-jit-anti-entropy-supervisor)
    (with-completion-fifo-gate s.gate
      (let ((peers-out
              (let lp ((keys s.peer-order) (acc '()))
                (if (null? keys)
                  (reverse acc)
                  (let ((slot (hash-get s.peers-ht (car keys))))
                    (if (anti-entropy-peer-slot? slot)
                      (using (p slot :- anti-entropy-peer-slot)
                        (lp (cdr keys)
                            (cons (hash ("host"                 p.host)
                                        ("port"                 p.port)
                                        ("consecutive_failures" p.consecutive-failures)
                                        ("next_eligible_ms"     p.next-eligible-ms)
                                        ("last_backoff_ms"      p.last-backoff-ms)
                                        ("total_probes"         p.total-probes)
                                        ("total_admitted"       p.total-admitted)
                                        ("total_errors"         p.total-errors)
                                        ("total_self_heals"     p.total-self-heals)
                                        ("last_http_status"     p.last-http-status)
                                        ("last_error"           p.last-error))
                                  acc)))
                      (lp (cdr keys) acc)))))))
        (hash ("peers_registered"      (length s.peer-order))
              ("base_backoff_ms"       s.base-backoff-ms)
              ("max_backoff_ms"        s.max-backoff-ms)
              ("timeout_sec"           s.timeout-sec)
              ("ticks_run"             s.ticks-run)
              ("total_admitted"        s.total-admitted)
              ("total_errors"          s.total-errors)
              ("total_self_heals"      s.total-self-heals)
              ("total_skipped_backoff" s.total-skipped-backoff)
              ("last_tick_ms"          s.last-tick-ms)
              ("peers"                 peers-out))))))

;; ============================================================================
;; Managed Default Supervisor & Unified-Plane HTTP Route Dispatcher
;; (Lean 4 Theorem 42; Quint `actuator_unified_plane.qnt` [NEG 17..18])
;; ============================================================================

(def *default-anti-entropy-gate* (make-completion-fifo-gate 'default-trace-jit-anti-entropy))
(def *default-anti-entropy-sup-box* (make-atomic-box #f))

(def (default-trace-jit-anti-entropy-supervisor) => trace-jit-anti-entropy-supervisor
  (let ((cur (atomic-box-ref *default-anti-entropy-sup-box* (memory-order acquire))))
    (if (trace-jit-anti-entropy-supervisor? cur)
      cur
      (:- (with-completion-fifo-gate *default-anti-entropy-gate*
            (or (atomic-box-ref *default-anti-entropy-sup-box* (memory-order acquire))
                (let ((sup (create-trace-jit-anti-entropy-supervisor)))
                  (atomic-box-set! *default-anti-entropy-sup-box* sup (memory-order release))
                  sup)))
          trace-jit-anti-entropy-supervisor))))

(def (reset-default-trace-jit-anti-entropy-supervisor!) => :void
  (with-completion-fifo-gate *default-anti-entropy-gate*
    (atomic-box-set! *default-anti-entropy-sup-box* #f (memory-order release)))
  (void))

;; Atomic all-or-nothing peer-ring batch registration under `s.gate`.
;; Enforces `+trace-jit-reconcile-max-peers+` strictly BEFORE mutating state
;; (zero partial admission on cap overflow).
;; Returns `(values ok? error-string-or-#f)`.
(def (trace-jit-anti-entropy-register-peers!
       (sup : trace-jit-anti-entropy-supervisor)
       (peer-pairs : :list)
       replace?: (replace? : :boolean := #f)
       base-backoff-ms: (base-ms-opt #f)
       max-backoff-ms: (max-ms-opt #f)
       timeout-sec: (to-sec-opt #f))
  (for-each
    (lambda (p)
      (%validate-peer-endpoint! (:- (car p) :string) (:- (cdr p) :fixnum)))
    peer-pairs)
  (using (s sup :- trace-jit-anti-entropy-supervisor)
    (with-completion-fifo-gate s.gate
      (let* ((eff-base (if (fixnum? base-ms-opt) base-ms-opt s.base-backoff-ms))
             (eff-max  (if (fixnum? max-ms-opt) max-ms-opt s.max-backoff-ms))
             (eff-to   (if (real? to-sec-opt) (exact->inexact to-sec-opt) s.timeout-sec)))
        (cond
          ((or (fx<= eff-base 0) (fx< eff-max eff-base))
           (values #f "invalid-backoff-bounds"))
          ((or (<= eff-to 0.0) (> eff-to +trace-jit-reconcile-max-timeout-sec+))
           (values #f "invalid-timeout-sec"))
          (else
           ;; Deduplicate incoming keys and compute resulting ring size before mutation
           (let* ((seen-in (make-hash-table))
                  (uniq-in
                    (let lp ((xs peer-pairs) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let* ((h (:- (caar xs) :string))
                               (p (:- (cdar xs) :fixnum))
                               (k (%peer-key h p)))
                          (if (hash-key? seen-in k)
                            (lp (cdr xs) acc)
                            (begin
                              (hash-put! seen-in k #t)
                              (lp (cdr xs) (cons (list k h p) acc))))))))
                  (new-cnt
                    (if replace?
                      (length uniq-in)
                      (let lp ((xs uniq-in) (add 0))
                        (if (null? xs)
                          (fx+ (length s.peer-order) add)
                          (lp (cdr xs)
                              (if (hash-key? s.peers-ht (caar xs)) add (fx+ add 1))))))))
             (if (fx> new-cnt +trace-jit-reconcile-max-peers+)
               (values #f "peers-ring-capacity-exceeded")
               (begin
                 (when replace?
                   (set! s.peers-ht (make-hash-table))
                   (set! s.peer-order '()))
                 (set! s.base-backoff-ms eff-base)
                 (set! s.max-backoff-ms eff-max)
                 (set! s.timeout-sec eff-to)
                 (for-each
                   (lambda (ent)
                     (let ((k (car ent)) (h (cadr ent)) (p (caddr ent)))
                       (unless (hash-key? s.peers-ht k)
                         (hash-put! s.peers-ht k
                                    (make-anti-entropy-peer-slot h p 0 0 0 0 0 0 0 0 ""))
                         (set! s.peer-order (append s.peer-order (list k))))))
                   uniq-in)
                 (values #t #f))))))))))

(def (%ae-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%ae-parse-json (body : :string))
  (let ((v (tl-parse-json body)))
    (and (hash-table? v) v)))

;; Composable HTTP dispatcher for managed anti-entropy Trace-JIT mesh routes:
;;   - `POST /v1/emmu/gossip/trace-jit/reconcile/peers`
;;   - `POST /v1/emmu/gossip/trace-jit/reconcile/tick`
;;   - `GET  /v1/emmu/gossip/trace-jit/reconcile/status`
(def (dispatch-trace-jit-anti-entropy-route
       (method : :string)
       (path   : :string)
       (body   : :string)
       firewall-quarantined?-fn: (fw-quarantined? #f)
       supervisor-opt:           (sup-opt #f))
  (let ((sup (if (trace-jit-anti-entropy-supervisor? sup-opt)
               (:- sup-opt trace-jit-anti-entropy-supervisor)
               (default-trace-jit-anti-entropy-supervisor))))
    (cond
      ;; 1. Register / update supervised peer ring (`<= 16`, firewall-guarded)
      ((and (string=? method "POST")
            (string=? path "/v1/emmu/gossip/trace-jit/reconcile/peers"))
       (let ((j (%ae-parse-json body)))
         (if (not j)
           (%ae-json-resp #f 400 (hash ("error" "invalid-json-body")))
           (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+)))
             (cond
               ((or (eq? tenant 'invalid) (<= tenant 0))
                (%ae-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
               ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
                (%ae-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
               (else
                (let-values (((peers perr) (parse-trace-jit-reconcile-peers (hash-get j "peers"))))
                  (if perr
                    (%ae-json-resp #f 400 (hash ("error" perr)))
                    (let* ((has-rep? (hash-key? j "replace"))
                           (raw-rep  (and has-rep? (hash-get j "replace")))
                           (rep-ok?  (or (not has-rep?) (boolean? raw-rep)))
                           (has-bbo? (hash-key? j "base_backoff_ms"))
                           (raw-bbo  (and has-bbo? (hash-get j "base_backoff_ms")))
                           (bbo-ok?  (or (not has-bbo?) (and (fixnum? raw-bbo) (fx> raw-bbo 0))))
                           (has-mbo? (hash-key? j "max_backoff_ms"))
                           (raw-mbo  (and has-mbo? (hash-get j "max_backoff_ms")))
                           (mbo-ok?  (or (not has-mbo?) (and (fixnum? raw-mbo) (fx> raw-mbo 0))))
                           (has-to?  (hash-key? j "timeout_sec"))
                           (raw-to   (and has-to? (hash-get j "timeout_sec")))
                           (to-ok?   (or (not has-to?)
                                         (and (real? raw-to) (> raw-to 0.0)
                                              (<= raw-to +trace-jit-reconcile-max-timeout-sec+)))))
                      (cond
                        ((not rep-ok?) (%ae-json-resp #f 400 (hash ("error" "invalid-replace-flag"))))
                        ((or (not bbo-ok?) (not mbo-ok?))
                         (%ae-json-resp #f 400 (hash ("error" "invalid-backoff-bounds"))))
                        ((not to-ok?) (%ae-json-resp #f 400 (hash ("error" "invalid-timeout-sec"))))
                        (else
                         (let-values (((ok? rerr)
                                       (trace-jit-anti-entropy-register-peers!
                                         sup peers
                                         replace?: (and has-rep? raw-rep)
                                         base-backoff-ms: (and has-bbo? raw-bbo)
                                         max-backoff-ms:  (and has-mbo? raw-mbo)
                                         timeout-sec:     (and has-to? raw-to))))
                           (if ok?
                             (%ae-json-resp #t 200 (trace-jit-anti-entropy-status sup))
                             (%ae-json-resp #f 400 (hash ("error" rerr))))))))))))))))

      ;; 2. Trigger one adaptive anti-entropy tick over live TCP peers (firewall-guarded)
      ((and (string=? method "POST")
            (string=? path "/v1/emmu/gossip/trace-jit/reconcile/tick"))
       (let ((j (if (fx= (string-length body) 0) (make-hash-table) (%ae-parse-json body))))
         (if (not j)
           (%ae-json-resp #f 400 (hash ("error" "invalid-json-body")))
           (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+)))
             (cond
               ((or (eq? tenant 'invalid) (<= tenant 0))
                (%ae-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
               ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
                (%ae-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
               (else
                (let* ((has-now? (hash-key? j "now_ms"))
                       (raw-now  (and has-now? (hash-get j "now_ms")))
                       (now-ok?  (or (not has-now?) (and (exact-integer? raw-now) (>= raw-now 0)))))
                  (if (not now-ok?)
                    (%ae-json-resp #f 400 (hash ("error" "invalid-now-ms")))
                    (let-values (((all-ok? rep)
                                  (trace-jit-anti-entropy-tick!
                                    sup now-ms: (and has-now? raw-now))))
                      (%ae-json-resp (and all-ok? #t) 200 rep))))))))))

      ;; 3. Read-only anti-entropy supervisor status & bounded-backoff telemetry
      ((and (string=? method "GET")
            (string=? path "/v1/emmu/gossip/trace-jit/reconcile/status"))
       (%ae-json-resp #t 200 (trace-jit-anti-entropy-status sup)))

      (else #f))))
