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
  refresh-serve-dynamic-config-cache!
  poll-serve-dynamic-config!
  poll-serve-dynamic-config-throttled!
  set-serve-dynamic-config-poll-stride!
  active-serve-config-snapshot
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

;; Immutable tear-free single-snapshot bundle published via one acquire/release atomic box.
(defstruct serve-config-snapshot (rt gen proto desc) final: #t)

;; Retained box reference for downstream `(unbox *active-serve-dynamic-config*)` callers.
(def *active-serve-dynamic-config* (box #f))

;; Wait-free tear-free `:std/sync/atomic` single-snapshot boxes refreshed on generation flip.
(def *active-serving-snapshot-ab* (make-atomic-box #f))
(def *active-models-snapshot-ab*  (make-atomic-box #f))
(def *serve-config-ticks-af*      (make-atomic-fxbox 0))
(def *serve-config-stride-af*     (make-atomic-fxbox 64))

(def (%refresh-serve-hot-caches! rt)
  (if rt
    (let ((dids (dynamic-config-domain-ids rt)))
      (when (memq 'serving dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'serving))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-serving-snapshot-ab* bundle (memory-order release))))
      (when (memq 'models dids)
        (let* ((snap   (dynamic-config-active-snapshot rt 'models))
               (bundle (make-serve-config-snapshot
                         rt (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))))
          (atomic-box-set! *active-models-snapshot-ab* bundle (memory-order release))))
      #t)
    (begin
      (atomic-box-set! *active-serving-snapshot-ab* #f (memory-order release))
      (atomic-box-set! *active-models-snapshot-ab* #f (memory-order release))
      #f)))

(def (refresh-serve-dynamic-config-cache! (rt-override #f))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or rt-override
                   (and snap (serve-config-snapshot-rt snap))
                   (unbox *active-serve-dynamic-config*))))
    (when rt
      (set-box! *active-serve-dynamic-config* rt)
      (%refresh-serve-hot-caches! rt))
    #t))

(def (set-serve-dynamic-config-poll-stride! stride)
  (atomic-fxbox-set! *serve-config-stride-af*
                     (if (and (fixnum? stride) (fx> stride 0)) stride 1)
                     (memory-order release))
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

(def (%serve-snapshot-stale? rt)
  (let ((dids (dynamic-config-domain-ids rt)))
    (or (and (memq 'serving dids)
             (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'serving)
                              (serve-config-snapshot-gen snap))))))
        (and (memq 'models dids)
             (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
               (not (and snap
                         (eq? (serve-config-snapshot-rt snap) rt)
                         (fx= (dynamic-config-active-gen rt 'models)
                              (serve-config-snapshot-gen snap)))))))))

(def (poll-serve-dynamic-config!)
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or (unbox *active-serve-dynamic-config*)
                   (and snap (serve-config-snapshot-rt snap)))))
    (if rt
      (let ((n (dynamic-config-poll-watched! rt)))
        (when (or (fx> n 0) (%serve-snapshot-stale? rt))
          (%refresh-serve-hot-caches! rt))
        n)
      0)))

(def (poll-serve-dynamic-config-throttled!)
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (rt   (or (unbox *active-serve-dynamic-config*)
                   (and snap (serve-config-snapshot-rt snap)))))
    (if (not rt)
      0
      (let* ((ticks  (fx+ (atomic-fxbox-fetch-add! *serve-config-ticks-af* 1 (memory-order acquire-release)) 1))
             (stride (atomic-fxbox-ref *serve-config-stride-af* (memory-order acquire))))
        (if (fx< ticks stride)
          0
          (begin
            (atomic-fxbox-set! *serve-config-ticks-af* 0 (memory-order release))
            (let ((n (dynamic-config-poll-watched! rt)))
              (when (or (fx> n 0) (%serve-snapshot-stale? rt))
                (%refresh-serve-hot-caches! rt))
              n)))))))

;; Tear-free O(1) snapshot reader returning `(values gen proto desc)`.
(def (active-serve-config-snapshot (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (if snap
        (values (serve-config-snapshot-gen snap)
                (serve-config-snapshot-proto snap)
                (serve-config-snapshot-desc snap))
        (values -1 #f #f))))
   (else
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (if rt
        (let ((s (dynamic-config-active-snapshot rt domain-id)))
          (values (vector-ref s 0) (vector-ref s 1) (vector-ref s 2)))
        (values -1 #f #f))))))

;; Lock-free O(1) read of the active immutable POO prototype / lowered struct.
(def (active-serve-config-proto (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-proto snap))))
   (else
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-proto rt domain-id))))))

(def (active-serve-config-desc (domain-id 'serving))
  (cond
   ((eq? domain-id 'serving)
    (let ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   ((eq? domain-id 'models)
    (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
      (and snap (serve-config-snapshot-desc snap))))
   (else
    (let ((rt (unbox *active-serve-dynamic-config*)))
      (and rt (dynamic-config-active-desc rt domain-id))))))

(def (active-serve-models-desc)
  (let ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire))))
    (and snap (serve-config-snapshot-desc snap))))

(def (active-serve-default-model-id (fallback "qwen4-35b-a3b-moe"))
  (let* ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-default-model-id d)
      fallback)))

(def (active-serve-model-profile-ids (fallback '(qwen4-35b-a3b-moe)))
  (let* ((snap (atomic-box-ref *active-models-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (model-catalog-desc? d)
      (model-catalog-desc-active-profile-ids d)
      fallback)))

(def (active-serve-default-max-tokens (fallback 32))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-max-gen-tokens d)
      fallback)))

(def (active-serve-enable-thinking? (fallback #t))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-enable-thinking d)
      fallback)))

(def (active-serve-thinking-max-tokens (fallback 256))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-thinking-max-tokens d)
      fallback)))

(def (active-serve-answer-max-tokens (fallback 128))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-answer-max-tokens d)
      fallback)))

(def (active-serve-fact-projection-mode (fallback 'dfa-constrained))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-fact-projection-mode d)
      fallback)))

(def (active-serve-rewind-role-boundary? (fallback #t))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
    (if (host-symbiotic-serving-desc? d)
      (host-symbiotic-serving-desc-rewind-role-boundary d)
      fallback)))

(def (active-serve-gdn-snapshot-slots (fallback 4))
  (let* ((snap (atomic-box-ref *active-serving-snapshot-ab* (memory-order acquire)))
         (d    (and snap (serve-config-snapshot-desc snap))))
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
