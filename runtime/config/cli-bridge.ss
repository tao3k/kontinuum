;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified `kontinuum` CLI & Server Bridge for `Runtime.config`
;;; (`runtime/config/cli-bridge.ss`):
;;;
;;; Connects the single `kontinuum` binary (`serve --config-dir <DIR>` and
;;; `config sync|show|check --config-dir <DIR>`) to `Runtime.config`'s
;;; declarative `<DIR>/interface.ss` loader with ZERO rigid folder rules.
;;;
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI.

(import :tao3k/kontinuum/profiles/config/objects
        "dynamic-config.ss")

(export
  *active-serve-dynamic-config*
  bootstrap-serve-dynamic-config!
  poll-serve-dynamic-config!
  poll-serve-dynamic-config-throttled!
  set-serve-dynamic-config-poll-stride!
  active-serve-config-proto
  active-serve-config-desc
  active-serve-default-max-tokens
  active-serve-enable-thinking?
  active-serve-thinking-max-tokens
  active-serve-answer-max-tokens
  active-serve-fact-projection-mode
  active-serve-rewind-role-boundary?
  active-serve-gdn-snapshot-slots
  run-kontinuum-config-subcommand!)

(def *active-serve-dynamic-config* (box #f))
;; Lock-free hot-path caches refreshed ONLY on generation flip (exact 0.0 B/op in hot loop!)
(def *active-serving-proto-cache* (box #f))
(def *active-serving-desc-cache* (box #f))
(def *active-serving-gen-cache* (box -1))
;; Preallocated 2-slot s64vector for exact 0.0 B/op hot-loop throttling:
;;   0: tick counter, 1: poll stride (check filesystem mtime once per `stride` ticks)
(def *serve-config-throttle*
  (let ((v (make-s64vector 2 0)))
    (s64vector-set! v 1 64)
    v))

(def (%refresh-serve-hot-caches! rt)
  (when rt
    (set-box! *active-serving-proto-cache* (dynamic-config-active-proto rt 'serving))
    (set-box! *active-serving-desc-cache* (dynamic-config-active-desc rt 'serving))
    (set-box! *active-serving-gen-cache* (dynamic-config-active-gen rt 'serving))))

(def (set-serve-dynamic-config-poll-stride! stride)
  (s64vector-set! *serve-config-throttle* 1 (if (fx> stride 0) stride 1))
  (s64vector-set! *serve-config-throttle* 0 0)
  #t)

;; Called at `kontinuum serve --config-dir <DIR>` startup:
;; syncs `.synced-domains.json` + starter `interface.ss` (if absent), loads
;; all declared bindings from `<DIR>/interface.ss`, and arms file-mtime watches.
(def (bootstrap-serve-dynamic-config! config-dir (iface DefaultConfigInterface.))
  (if (and (string? config-dir) (fx> (string-length config-dir) 0))
    (let ((rt (make-dynamic-config-runtime iface config-dir: config-dir)))
      (dynamic-config-sync-dir! rt config-dir)
      (let ((n (dynamic-config-load-dir! rt config-dir)))
        (dynamic-config-watch-dir! rt config-dir)
        (set-box! *active-serve-dynamic-config* rt)
        (%refresh-serve-hot-caches! rt)
        (values rt n)))
    (values #f 0)))

(def (poll-serve-dynamic-config!)
  (let ((rt (unbox *active-serve-dynamic-config*)))
    (if rt
      (let ((n (dynamic-config-poll-watched! rt)))
        (when (or (fx> n 0)
                  (not (fx= (dynamic-config-active-gen rt 'serving) (unbox *active-serving-gen-cache*))))
          (%refresh-serve-hot-caches! rt))
        n)
      0)))

;; Ultra-low-overhead hot-loop poll:
;;   - Fast path (`ticks < stride`): 1 fixnum increment + 1 fixnum compare -> 0.0 B/op, ~10 ns!
;;   - Slow path (once every `stride` ticks): checks `<config-dir>/interface.ss` & declared leaves
;;     and refreshes the lock-free hot-path caches ONLY when a generation actually flips.
(def (poll-serve-dynamic-config-throttled!)
  (let ((rt (unbox *active-serve-dynamic-config*)))
    (if (not rt)
      0
      (let* ((v      *serve-config-throttle*)
             (ticks  (fx+ (s64vector-ref v 0) 1))
             (stride (s64vector-ref v 1)))
        (if (fx< ticks stride)
          (begin
            (s64vector-set! v 0 ticks)
            0)
          (begin
            (s64vector-set! v 0 0)
            (let ((n (dynamic-config-poll-watched! rt)))
              (when (fx> n 0) (%refresh-serve-hot-caches! rt))
              n)))))))

;; Lock-free O(1) read of the active immutable POO prototype / lowered struct.
(def (active-serve-config-proto (domain-id 'serving))
  (if (eq? domain-id 'serving)
    (unbox *active-serving-proto-cache*)
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-proto rt domain-id)))))

(def (active-serve-config-desc (domain-id 'serving))
  (if (eq? domain-id 'serving)
    (unbox *active-serving-desc-cache*)
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-desc rt domain-id)))))

;; Exact 0.0 B/op typed struct slot reads for `kontinuum-serve` request hot loop.
(def (active-serve-default-max-tokens (fallback 32))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-max-gen-tokens d)
      fallback)))

(def (active-serve-enable-thinking? (fallback #t))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-enable-thinking d)
      fallback)))

(def (active-serve-thinking-max-tokens (fallback 256))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-thinking-max-tokens d)
      fallback)))

(def (active-serve-answer-max-tokens (fallback 128))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-answer-max-tokens d)
      fallback)))

(def (active-serve-fact-projection-mode (fallback 'dfa-constrained))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-fact-projection-mode d)
      fallback)))

(def (active-serve-rewind-role-boundary? (fallback #t))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-rewind-role-boundary d)
      fallback)))

(def (active-serve-gdn-snapshot-slots (fallback 4))
  (let ((d (unbox *active-serving-desc-cache*)))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-gdn-snapshot-slots d)
      fallback)))

;; Parse `--config-dir <DIR>` (or positional `<DIR>`) from subcommand args.
(def (%parse-config-dir-arg args)
  (let lp ((xs args) (dir #f) (dom #f))
    (cond
     ((null? xs) (values dir dom))
     ((and (or (string=? (car xs) "--config-dir") (string=? (car xs) "-c"))
           (pair? (cdr xs)))
      (lp (cddr xs) (cadr xs) dom))
     ((and (string=? (car xs) "--domain") (pair? (cdr xs)))
      (lp (cddr xs) dir (string->symbol (cadr xs))))
     ((not dir)
      (lp (cdr xs) (car xs) dom))
     (else
      (lp (cdr xs) dir dom)))))

;; Execute `kontinuum config <sync|show|check> --config-dir <DIR> [--domain <id>]`.
;; Returns exit code `0` on success, `2` on usage/validation error.
(def (run-kontinuum-config-subcommand! args (iface DefaultConfigInterface.))
  (if (or (null? args)
          (string=? (car args) "help")
          (string=? (car args) "--help")
          (string=? (car args) "-h"))
    (begin
      (displayln "Usage:")
      (displayln "  kontinuum config sync  --config-dir <DIR>")
      (displayln "  kontinuum config show  --config-dir <DIR> [--domain <id>]")
      (displayln "  kontinuum config check --config-dir <DIR>")
      0)
    (let ((action (car args)))
      (let-values (((dir dom) (%parse-config-dir-arg (cdr args))))
        (if (not (and (string? dir) (fx> (string-length dir) 0)))
          (begin
            (displayln "ERROR: missing --config-dir <DIR>")
            2)
          (let ((rt (make-dynamic-config-runtime iface config-dir: dir)))
            (cond
             ((string=? action "sync")
              (dynamic-config-sync-dir! rt dir)
              (displayln "CONFIG_SYNC_OK dir=" dir " domains=" (dynamic-config-domain-ids rt))
              0)
             ((string=? action "show")
              (dynamic-config-load-dir! rt dir)
              (let ((dids (if dom (list dom) (dynamic-config-domain-ids rt))))
                (for-each
                  (lambda (d)
                    (displayln "[" d "] " (dynamic-config-export-json-string rt d)))
                  dids))
              0)
             ((string=? action "check")
              (with-catch
                (lambda (e)
                  (displayln "CONFIG_CHECK_FAIL: "
                             (call-with-output-string (lambda (p) (display-exception e p))))
                  2)
                (lambda ()
                  (let* ((entries (dynamic-config-parse-dir-interface dir))
                         (loaded  (dynamic-config-load-dir! rt dir)))
                    (displayln "CONFIG_CHECK_OK dir=" dir
                               " declared_domains=" (length entries)
                               " loaded_leaves=" loaded)
                    0))))
             (else
              (displayln "ERROR: unknown config action: " action)
              2))))))))
