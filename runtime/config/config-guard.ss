;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Configuration Governance Guards, Path Confinement, and
;;; Atomic Persistence Helpers (`runtime/config/config-guard.ss`).
;;;
;;; Aligned with `docs/30-39-architecture/31.01-kontinuum-architecture-and-runtime.org`
;;; and `docs/40-49-specs/40.01-kontinuum-unified-design-and-specification.org`.
;;; Pure Gerbil Scheme built on `:std/sync/atomic`, zero C/FFI, zero raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object
                 .def .@ .ref .slot? .all-slots object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-path-expand host-storage-path-normalize host-storage-rename-file))

(export
  ConfigGuardContract.
  config-guard-sealed?
  config-safe-identifier-symbol?
  config-confine-path!
  config-atomic-write-string!
  config-verify-scheme-layer-retired!
  config-verify-cold-slots-immutable!
  config-verify-trial-metrics
  config-regime-strict-cold-lock? config-guard-fault-count reset-config-guard-fault-count!)

(def *config-guard-fault-count* (make-atomic-fxbox 0))
(def (config-guard-fault-count) => :fixnum (atomic-fxbox-ref *config-guard-fault-count* (memory-order acquire)))
(def (reset-config-guard-fault-count!) => :void (atomic-fxbox-set! *config-guard-fault-count* 0 (memory-order release)) (void))
(def (%config-guard-record-fault! _e) (atomic-fxbox-fetch-add! *config-guard-fault-count* 1 (memory-order relaxed)) (void))

(def *config-atomic-write-seq-b* (make-atomic-fxbox 0))

;; Strict alphanumeric/dot/dash/underscore identifier check (blocks `/`, `\`, `..`, NUL).
(def (config-safe-identifier-symbol? sym)
  (and (symbol? sym)
       (let* ((s (symbol->string sym))
              (n (string-length s)))
         (and (fx> n 0)
              (not (string=? s "."))
              (not (string=? s ".."))
              (let lp ((i 0))
                (if (fx>= i n)
                  #t
                  (let ((c (string-ref s i)))
                    (if (or (and (char>=? c #\a) (char<=? c #\z))
                            (and (char>=? c #\A) (char<=? c #\Z))
                            (and (char>=? c #\0) (char<=? c #\9))
                            (char=? c #\-)
                            (char=? c #\_)
                            (char=? c #\.))
                      (if (and (char=? c #\.)
                               (fx< (fx+ i 1) n)
                               (char=? (string-ref s (fx+ i 1)) #\.))
                        #f
                        (lp (fx+ i 1)))
                      #f))))))))

(def (%strip-trailing-slashes s)
  (let lp ((n (string-length s)))
    (if (and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\/))
      (lp (fx- n 1))
      (substring s 0 n))))

(def (%split-path-segments s)
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n)
        (reverse (if (fx> i start) (cons (substring s start i) acc) acc)))
       ((char=? (string-ref s i) #\/)
        (lp (fx+ i 1) (fx+ i 1)
            (if (fx> i start) (cons (substring s start i) acc) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%string-contains-char? s ch)
  (let ((n (string-length s)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) #f)
       ((char=? (string-ref s i) ch) #t)
       (else (lp (fx+ i 1)))))))

;; O(N) single-allocation lexical path canonicalizer (no quadratic string-append).
(def (%lexical-clean-abs-path p)
  (let ((segs (%split-path-segments p)))
    (let lp ((xs segs) (acc '()) (total-len 0))
      (cond
       ((null? xs)
        (if (null? acc)
          "/"
          (let ((out (make-string total-len #\/)))
            (let fill ((ys (reverse acc)) (pos 0))
              (if (null? ys)
                out
                (let* ((seg (car ys))
                       (slen (string-length seg)))
                  (string-set! out pos #\/)
                  (let cp ((k 0))
                    (when (fx< k slen)
                      (string-set! out (fx+ pos 1 k) (string-ref seg k))
                      (cp (fx+ k 1))))
                  (fill (cdr ys) (fx+ pos 1 slen))))))))
       ((string=? (car xs) ".")
        (lp (cdr xs) acc total-len))
       (else
        (let ((seg (car xs)))
          (lp (cdr xs) (cons seg acc) (fx+ total-len 1 (string-length seg)))))))))

;; Zero-allocation directory prefix containment check.
(def (%has-dir-prefix? path clean-root)
  (let ((sn (string-length path))
        (rn (string-length clean-root)))
    (if (string=? clean-root "/")
      (and (fx> sn 1) (char=? (string-ref path 0) #\/))
      (and (fx> sn (fx+ rn 1))
           (char=? (string-ref path rn) #\/)
           (let lp ((i 0))
             (or (fx>= i rn)
                 (and (char=? (string-ref path i) (string-ref clean-root i))
                      (lp (fx+ i 1)))))))))

(def (%deepest-existing-ancestor p)
  (let lp ((cur p))
    (cond
     ((host-storage-file-exists? cur) cur)
     ((or (string=? cur "/") (string=? cur "")) #f)
     (else
      (let ((parent (%strip-trailing-slashes (path-directory cur))))
        (if (string=? parent cur) #f (lp parent)))))))

;; Confine `raw-path` strictly inside `base-dir`, rejecting NUL bytes, backslashes,
;; `..` parent traversal segments, external absolute paths, and symlink escapes.
(def (config-confine-path! base-dir raw-path (context-label "config-path"))
  (unless (and (string? base-dir) (fx> (string-length base-dir) 0))
    (error "Runtime.config: invalid base directory" context-label base-dir))
  (unless (and (string? raw-path) (fx> (string-length raw-path) 0))
    (error "Runtime.config: invalid path string" context-label raw-path))
  (when (or (%string-contains-char? raw-path #\nul)
            (%string-contains-char? raw-path #\\))
    (error "Runtime.config: disallowed path character" context-label raw-path))
  (let ((raw-segs (%split-path-segments raw-path)))
    (when (let lp ((xs raw-segs))
            (and (pair? xs)
                 (or (string=? (car xs) "..") (lp (cdr xs)))))
      (error "Runtime.config: parent directory traversal rejected" context-label raw-path)))
  (let* ((abs-base   (%lexical-clean-abs-path (host-storage-path-expand base-dir)))
         (expanded   (%lexical-clean-abs-path (host-storage-path-expand raw-path abs-base))))
    (unless (%has-dir-prefix? expanded abs-base)
      (error "Runtime.config: path escapes configured root directory" context-label raw-path))
    ;; If base-dir exists on disk, also guard against symlink escapes in existing ancestors.
    (when (host-storage-file-exists? abs-base)
      (let* ((norm-base (%strip-trailing-slashes (host-storage-path-normalize abs-base)))
             (anc       (%deepest-existing-ancestor expanded)))
        (when anc
          (let ((norm-anc (%strip-trailing-slashes (host-storage-path-normalize anc))))
            (unless (or (string=? norm-anc norm-base)
                        (%has-dir-prefix? norm-anc norm-base))
              (error "Runtime.config: symlink ancestor escapes configured root directory"
                     context-label raw-path))))))
    expanded))

;; Atomic crash-safe string persistence via same-directory temp file + rename.
(def (config-atomic-write-string! target-path content)
  (let* ((pdir (path-directory target-path))
         (seq  (atomic-fxbox-fetch-add! *config-atomic-write-seq-b* 1 (memory-order relaxed)))
         (tmp  (string-append target-path ".tmp." (number->string seq)))
         (committed? #f))
    (unless (host-storage-file-exists? pdir)
      (host-storage-create-directory* pdir))
    (unwind-protect
      (begin
        (host-storage-call-with-output-file tmp (lambda (p) (display content p)))
        (host-storage-rename-file tmp target-path)
        (set! committed? #t)
        target-path)
      (when (and (not committed?) (host-storage-file-exists? tmp))
        (with-catch %config-guard-record-fault! (lambda () (host-storage-delete-file tmp)))))))

;; Reject retired slot tombstones present anywhere in a compiled Scheme POO layer.
(def (config-verify-scheme-layer-retired! domain-obj scheme-layer)
  (when (and (object? domain-obj) (object? scheme-layer) (.slot? domain-obj 'retired-slots))
    (let ((retired (.@ domain-obj retired-slots)))
      (when (pair? retired)
        (for-each
          (lambda (sym)
            (let ((ret (assq sym retired)))
              (when ret
                (error "Runtime.config: retired slot tombstone encountered in scheme overlay"
                       (list 'slot sym 'reason (cadr ret) 'replacement (cddr ret))))))
          (.all-slots scheme-layer))))))

;; Enforce post-composition cold-slot immutability across constant and computed slots.
(def (config-verify-cold-slots-immutable! domain-obj cur-proto eff-proto hot-swap?)
  (when (and hot-swap? (object? domain-obj) (object? cur-proto) (object? eff-proto)
             (.slot? domain-obj 'cold-slots))
    (let ((cold (.@ domain-obj cold-slots)))
      (for-each
        (lambda (cslot)
          (when (.slot? cur-proto cslot)
            (when (or (not (.slot? eff-proto cslot))
                      (not (equal? (.ref eff-proto cslot) (.ref cur-proto cslot))))
              (error "Runtime.config: cold slot cannot be hot-swapped live"
                     (list 'slot cslot 'hot-swappable? #f)))))
        cold))))

;; Strict non-negative bounded validation of evolution trial return tuple.
(def (config-verify-trial-metrics verified? jitter-pct score-milli energy-uj ram-kib max-jitter-pct)
  (cond
   ((not (boolean? verified?))
    (values #f 'goodhart-rolled-back "trial verification flag must be boolean"))
   ((not verified?)
    (values #f 'goodhart-rolled-back "unverified shadow candidate rejected without mutating live head"))
   ((not (and (fixnum? max-jitter-pct) (fx>= max-jitter-pct 0) (fx<= max-jitter-pct 100)))
    (values #f 'stutter-rolled-back "max-jitter-pct threshold out of valid [0, 100] bounds"))
   ((not (and (fixnum? jitter-pct) (fx>= jitter-pct 0) (fx<= jitter-pct 100)))
    (values #f 'stutter-rolled-back "host-jitter out of valid [0, 100] percent bounds"))
   ((fx> jitter-pct max-jitter-pct)
    (values #f 'stutter-rolled-back "host-jitter exceeded safe threshold without mutating live head"))
   ((not (and (fixnum? score-milli) (fx>= score-milli 0)))
    (values #f 'pareto-rolled-back "candidate score must be a non-negative fixnum"))
   ((not (and (fixnum? energy-uj) (fx>= energy-uj 0)))
    (values #f 'goodhart-rolled-back "candidate energy metric must be a non-negative fixnum"))
   ((not (and (fixnum? ram-kib) (fx>= ram-kib 0)))
    (values #f 'goodhart-rolled-back "candidate memory metric must be a non-negative fixnum"))
   (else
    (values #t 'ok ""))))

;; Regime-governed strict cold-slot lock policy (`cold-novelty` unconditionally locks cold slots).
(def (config-regime-strict-cold-lock? (regime-sym : :symbol) (explicit-lock? : :boolean))
  => :boolean
  (if (eq? regime-sym 'cold-novelty)
    #t
    (if explicit-lock? #t #f)))

(.def ConfigGuardContract.
  identity: 'runtime/config/config-guard-contract
  fail-closed-path-confinement?: #t
  atomic-rename-persistence?: #t
  cold-slot-immutability?: #t
  zero-alloc-prefix-check?: #t
  cold-novelty-locks-cold-slots?: #t)

(force-object ConfigGuardContract.)

(def (config-guard-sealed?) => :boolean
  (if (and (object? ConfigGuardContract.)
           (.@ ConfigGuardContract. fail-closed-path-confinement?)
           (.@ ConfigGuardContract. cold-novelty-locks-cold-slots?))
    #t #f))
