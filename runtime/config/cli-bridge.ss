;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCliBridge
;;;
;;; Unified `kontinuum` CLI & Server Bridge for `Runtime.config`:
;;; connects `serve --config-dir <DIR>` and `config sync|show|check` to
;;; `Runtime.config`'s declarative `<DIR>/interface.ss` loader with lock-free
;;; `:std/sync/atomic` hot-path caches for both `serving` and `models` domains.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/sync/atomic
        :tao3k/kontinuum/profiles/config/objects
        "dynamic-config.ss")

(export
  *active-serve-dynamic-config*
  bootstrap-serve-dynamic-config!
  poll-serve-dynamic-config!
  poll-serve-dynamic-config-throttled!
  set-serve-dynamic-config-poll-stride!
  active-serve-config-proto
  active-serve-config-desc
  active-serve-models-desc
  active-serve-default-model-id
  active-serve-model-profile-ids
  active-serve-default-max-tokens
  active-serve-enable-thinking?
  active-serve-thinking-max-tokens
  active-serve-answer-max-tokens
  active-serve-fact-projection-mode
  active-serve-rewind-role-boundary?
  active-serve-gdn-snapshot-slots
  run-kontinuum-config-subcommand!)

;; Retained as a standard box for backwards compatibility with downstream `(unbox *active-serve-dynamic-config*)`.
(def *active-serve-dynamic-config* (box #f))

;; Wait-free `:std/sync/atomic` hot-path caches refreshed only on generation flip.
(def *active-serving-proto-ab* (make-atomic-box #f))
(def *active-serving-desc-ab*  (make-atomic-box #f))
(def *active-serving-gen-af*   (make-atomic-fxbox -1))
(def *active-models-proto-ab*  (make-atomic-box #f))
(def *active-models-desc-ab*   (make-atomic-box #f))
(def *active-models-gen-af*    (make-atomic-fxbox -1))
(def *serve-config-ticks-af*   (make-atomic-fxbox 0))
(def *serve-config-stride-af*  (make-atomic-fxbox 64))

(def (%refresh-serve-hot-caches! rt)
  (when rt
    (when (memq 'serving (dynamic-config-domain-ids rt))
      (atomic-box-set! *active-serving-proto-ab* (dynamic-config-active-proto rt 'serving) (memory-order release))
      (atomic-box-set! *active-serving-desc-ab*  (dynamic-config-active-desc rt 'serving) (memory-order release))
      (atomic-fxbox-set! *active-serving-gen-af* (dynamic-config-active-gen rt 'serving) (memory-order release)))
    (when (memq 'models (dynamic-config-domain-ids rt))
      (atomic-box-set! *active-models-proto-ab* (dynamic-config-active-proto rt 'models) (memory-order release))
      (atomic-box-set! *active-models-desc-ab*  (dynamic-config-active-desc rt 'models) (memory-order release))
      (atomic-fxbox-set! *active-models-gen-af* (dynamic-config-active-gen rt 'models) (memory-order release)))))

(def (set-serve-dynamic-config-poll-stride! stride)
  (atomic-fxbox-set! *serve-config-stride-af* (if (fx> stride 0) stride 1) (memory-order release))
  (atomic-fxbox-set! *serve-config-ticks-af* 0 (memory-order release))
  #t)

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
                  (and (memq 'serving (dynamic-config-domain-ids rt))
                       (not (fx= (dynamic-config-active-gen rt 'serving)
                                 (atomic-fxbox-ref *active-serving-gen-af* (memory-order acquire)))))
                  (and (memq 'models (dynamic-config-domain-ids rt))
                       (not (fx= (dynamic-config-active-gen rt 'models)
                                 (atomic-fxbox-ref *active-models-gen-af* (memory-order acquire))))))
          (%refresh-serve-hot-caches! rt))
        n)
      0)))

(def (poll-serve-dynamic-config-throttled!)
  (let ((rt (unbox *active-serve-dynamic-config*)))
    (if (not rt)
      0
      (let* ((ticks  (fx+ (atomic-fxbox-fetch-add! *serve-config-ticks-af* 1 (memory-order relaxed)) 1))
             (stride (atomic-fxbox-ref *serve-config-stride-af* (memory-order acquire))))
        (if (fx< ticks stride)
          0
          (begin
            (atomic-fxbox-set! *serve-config-ticks-af* 0 (memory-order release))
            (let ((n (dynamic-config-poll-watched! rt)))
              (when (fx> n 0) (%refresh-serve-hot-caches! rt))
              n)))))))

;; Lock-free O(1) read of the active immutable POO prototype / lowered struct.
(def (active-serve-config-proto (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (atomic-box-ref *active-serving-proto-ab* (memory-order acquire)))
   ((eq? domain-id 'models)
    (atomic-box-ref *active-models-proto-ab* (memory-order acquire)))
   (else
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-proto rt domain-id))))))

(def (active-serve-config-desc (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (atomic-box-ref *active-serving-desc-ab* (memory-order acquire)))
   ((eq? domain-id 'models)
    (atomic-box-ref *active-models-desc-ab* (memory-order acquire)))
   (else
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-desc rt domain-id))))))

(def (active-serve-models-desc)
  (atomic-box-ref *active-models-desc-ab* (memory-order acquire)))

(def (active-serve-default-model-id (fallback "qwen4-35b-a3b-moe"))
  (let ((d (atomic-box-ref *active-models-desc-ab* (memory-order acquire))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-default-model-id d)
      fallback)))

(def (active-serve-model-profile-ids (fallback '(qwen4-35b-a3b-moe)))
  (let ((d (atomic-box-ref *active-models-desc-ab* (memory-order acquire))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-active-profile-ids d)
      fallback)))

(def (active-serve-default-max-tokens (fallback 32))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-max-gen-tokens d)
      fallback)))

(def (active-serve-enable-thinking? (fallback #t))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-enable-thinking d)
      fallback)))

(def (active-serve-thinking-max-tokens (fallback 256))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-thinking-max-tokens d)
      fallback)))

(def (active-serve-answer-max-tokens (fallback 128))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-answer-max-tokens d)
      fallback)))

(def (active-serve-fact-projection-mode (fallback 'dfa-constrained))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-fact-projection-mode d)
      fallback)))

(def (active-serve-rewind-role-boundary? (fallback #t))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-rewind-role-boundary d)
      fallback)))

(def (active-serve-gdn-snapshot-slots (fallback 4))
  (let ((d (atomic-box-ref *active-serving-desc-ab* (memory-order acquire))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-gdn-snapshot-slots d)
      fallback)))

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
