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
;;;   - Lean 4: `dev/proofs/lean/PersistentCpsMimoAnnihilationSafety.lean` (Section 16, Theorem 40)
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

(import (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        "trace-jit-gossip-wire.ss"
        "byzantine-gossip-peer-client.ss")

(export
  +anti-entropy-default-base-backoff-ms+
  +anti-entropy-default-max-backoff-ms+
  anti-entropy-backoff-ms
  (struct-out anti-entropy-peer-slot)
  (struct-out trace-jit-anti-entropy-supervisor)
  create-trace-jit-anti-entropy-supervisor
  trace-jit-anti-entropy-add-peer!
  trace-jit-anti-entropy-remove-peer!
  trace-jit-anti-entropy-tick!
  trace-jit-anti-entropy-status)

(def +anti-entropy-default-base-backoff-ms+ 250)
(def +anti-entropy-default-max-backoff-ms+  8000)

(def (%now-ms) => :integer
  (:- (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))) :integer))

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
