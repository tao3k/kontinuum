;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCodec
;;;
;;; Pure declarative JSON normalization (slot aliases, retired tombstones, and
;;; cold-slot immutability firewall), native Gerbil Scheme POO `$computed(self, super)`
;;; overlay compilation, `<config-dir>/interface.ss` parser, and `ModelProfile.`
;;; catalog JSON projection helpers.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :clan/poo/object
                 .def .@ .ref .slot? .all-slots .+ .has? object? force-object
                 make-object $constant-slot-spec $computed-slot-spec)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile)
        "config-guard.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-mtime-s host-storage-call-with-input-file host-storage-create-directory* host-storage-file-exists? host-storage-file-info host-storage-path-expand))

(export
  %dc-json-read-opts
  dc-now-us
  dc-file-mtime-sec
  dc-ensure-dir!
  dc-compose-opt
  dc-compose-domain-stack
  dc-normalize-json-datum-for-domain
  dc-compile-scheme-layer
  dc-decode-json-layer-for-domain
  dynamic-config-parse-dir-interface
  dc-str-split-slash
  dc-model-profile-summary-hash
  dc-domain-stack-precedence-valid?
  DynamicConfigCodecContract.
  dynamic-config-codec-sealed?)

(def %dc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (dc-now-us)
  (* (host-clock-now-s) 1000000.0))

(def (dc-file-mtime-sec path)
  (if (host-storage-file-exists? path)
    (host-file-info-mtime-s (host-storage-file-info path #t))
    -1.0))

(def (dc-ensure-dir! dir)
  (unless (host-storage-file-exists? dir)
    (host-storage-create-directory* dir)))

(def (dc-compose-opt base layer)
  (cond
   ((not layer) base)
   ((not base)  layer)
   (else (proto-compose layer base))))

;; Exact deterministic C3/C4 composition:
;;   UserCase > UserScheme(interface.ss) > Evolution > DomainBase(base.json) > BaseProfile
;; Explicit operator overrides (`case` and `scheme`) always outrank Evolution leaves.
(def (dc-compose-domain-stack base-proto jlayer slayer elayer clayer)
  (dc-compose-opt
    (dc-compose-opt
      (dc-compose-opt
        (dc-compose-opt base-proto jlayer)
        elayer)
      slayer)
    clayer))

;; Apply `domain.retired-slots` (fail-closed tombstone), `domain.slot-aliases`
;; (declarative value rewrite), and `domain.cold-slots` (`hot-swappable? = #f`
;; fail-closed guard when `hot-swap?` is `#t`).
(def (dc-normalize-json-datum-for-domain domain-obj cur-proto datum hot-swap?)
  (unless (hash-table? datum)
    (error "Runtime.config: JSON root must be an object"))
  (let ((aliases (if (.slot? domain-obj 'slot-aliases) (.@ domain-obj slot-aliases) '()))
        (retired (if (.slot? domain-obj 'retired-slots) (.@ domain-obj retired-slots) '()))
        (cold    (if (.slot? domain-obj 'cold-slots) (.@ domain-obj cold-slots) '()))
        (out     (make-hash-table))
        (notes   '()))
    (def (%cold-mutated? slot-sym new-val)
      (and hot-swap?
           (memq slot-sym cold)
           (or (not cur-proto)
               (not (.slot? cur-proto slot-sym))
               (let ((cur-v (.ref cur-proto slot-sym)))
                 (not (or (equal? new-val cur-v)
                          (and (symbol? cur-v) (string? new-val)
                               (string=? (symbol->string cur-v) new-val))))))))
    (hash-for-each
      (lambda (raw-k val)
        (let* ((sym (if (symbol? raw-k) raw-k (string->symbol raw-k)))
               (ret (assq sym retired))
               (ali (assq sym aliases)))
          (cond
           (ret
            (let ((reason (cadr ret))
                  (repl   (cddr ret)))
              (error "Runtime.config: retired slot tombstone encountered"
                     (list 'slot sym 'reason reason 'replacement repl))))
           (ali
            (let* ((target-sym (cadr ali))
                   (target-str (symbol->string target-sym))
                   (xform      (cddr ali))
                   (new-val    (if (procedure? xform) (xform val) val)))
              (when (%cold-mutated? target-sym new-val)
                (error "Runtime.config: cold slot cannot be hot-swapped live"
                       (list 'slot target-sym 'hot-swappable? #f)))
              (hash-put! out target-str new-val)
              (set! notes (cons (string-append "slot-alias: " (symbol->string sym)
                                               " -> " target-str)
                                notes))))
           (else
            (when (%cold-mutated? sym val)
              (error "Runtime.config: cold slot cannot be hot-swapped live"
                     (list 'slot sym 'hot-swappable? #f)))
            (hash-put! out (if (string? raw-k) raw-k (symbol->string sym)) val)))))
      datum)
    (values out (reverse notes))))

;; Rewrite `.@` forms inside dynamic Scheme POO overlays so `$computed(self, super)`
;; closures work natively without requiring compile-time macro expansion.
(def (%rewrite-poo-sexp expr)
  (cond
   ((not (pair? expr)) expr)
   ((eq? (car expr) 'quote) expr)
   ((and (eq? (car expr) '.@)
         (pair? (cdr expr))
         (pair? (cddr expr))
         (null? (cdddr expr))
         (symbol? (caddr expr)))
    (list '%poo-ref (%rewrite-poo-sexp (cadr expr)) (list 'quote (caddr expr))))
   (else
    (cons (%rewrite-poo-sexp (car expr))
          (%rewrite-poo-sexp (cdr expr))))))

(def (%eval-scheme-form expr)
  (let* ((rewritten (%rewrite-poo-sexp expr))
         (fn (eval (list 'lambda
                         '(%poo-ref .ref .slot? .all-slots .+ make-object
                           make-const-slot make-comp-slot proto-compose)
                         rewritten))))
    (fn .ref .ref .slot? .all-slots .+ make-object
        (lambda (v) ($constant-slot-spec v))
        (lambda (f) ($computed-slot-spec f))
        proto-compose)))

(def (dc-compile-scheme-layer scheme-str)
  (unless (and (string? scheme-str) (fx> (string-length scheme-str) 0))
    (error "Runtime.config: scheme layer must be a non-empty string" scheme-str))
  (let ((form (call-with-input-string scheme-str read)))
    (when (eof-object? form)
      (error "Runtime.config: empty Scheme layer form"))
    (cond
     ((and (pair? form) (eq? (car form) 'poo-overlay))
      (let ((specs
              (map (lambda (clause)
                     (cond
                      ((and (pair? clause) (eq? (car clause) '$computed)
                            (pair? (cdr clause)) (symbol? (cadr clause)) (pair? (cddr clause)))
                       (let ((fn (%eval-scheme-form (caddr clause))))
                         (unless (procedure? fn)
                           (error "Runtime.config: $computed requires (lambda (self super) ...)" (cadr clause)))
                         (cons (cadr clause) ($computed-slot-spec fn))))
                      ((and (pair? clause) (symbol? (car clause)) (pair? (cdr clause)))
                       (cons (car clause) ($constant-slot-spec (%eval-scheme-form (cadr clause)))))
                      (else (error "Runtime.config: invalid overlay clause" clause))))
                   (cdr form))))
        (make-object slots: specs supers: '() defaults: '())))
     (else
      (let ((val (%eval-scheme-form form)))
        (cond
         ((object? val) val)
         ((and (list? val) (pair? val) (pair? (car val)))
          (make-object
            slots: (map (lambda (entry)
                          (cons (car entry) ($constant-slot-spec (cdr entry))))
                        val)
            supers: '() defaults: '()))
         (else
          (error "Runtime.config: Scheme file must evaluate to POO object, alist, or (poo-overlay ...)" val))))))))

(def (dc-decode-json-layer-for-domain dom cur-proto json-str source hot-swap?)
  (let* ((raw-datum (string->json json-str %dc-json-read-opts)))
    (let-values (((norm-datum notes) (dc-normalize-json-datum-for-domain dom cur-proto raw-datum hot-swap?)))
      (values (json-proto-datum (.@ dom contract) norm-datum source: source)
              notes))))

;; Parse `<config-dir>/interface.ss` declarative domain bindings with zero rigid folder rules.
(def (dynamic-config-parse-dir-interface dir)
  (let ((ifile (host-storage-path-expand "interface.ss" dir)))
    (if (not (host-storage-file-exists? ifile))
      '()
      (let ((form (host-storage-call-with-input-file ifile read)))
        (unless (and (pair? form) (eq? (car form) 'config-interface))
          (error "Runtime.config: <config-dir>/interface.ss must be (config-interface (domain ...) ...)" ifile))
        (map (lambda (clause)
               (unless (and (pair? clause) (eq? (car clause) 'domain)
                            (pair? (cdr clause)) (symbol? (cadr clause)))
                 (error "Runtime.config: invalid (domain <id> ...) entry in interface.ss" clause))
               (let* ((did (cadr clause))
                      (bindings
                        (map (lambda (b)
                               (unless (and (pair? b) (memq (car b) '(json scheme evolution case))
                                            (pair? (cdr b)) (string? (cadr b)))
                                 (error "Runtime.config: invalid binding in domain" did b))
                               (cons (car b) (config-confine-path! dir (cadr b) "interface.ss")))
                             (cddr clause))))
                 (cons did bindings)))
             (cdr form))))))

(def (dc-str-split-slash s)
  (unless (string? s)
    (error "Runtime.config: dc-str-split-slash requires a string" s))
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n)
        (reverse (if (fx> i start) (cons (substring s start i) acc) acc)))
       ((char=? (string-ref s i) #\/)
        (lp (fx+ i 1) (fx+ i 1)
            (if (fx> i start) (cons (substring s start i) acc) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%sym->str-safe v fallback)
  (cond
   ((symbol? v) (symbol->string v))
   ((string? v) v)
   (else fallback)))

;; Project a registered `ModelProfile.` POO prototype into a wire-safe JSON hash.
(def (dc-model-profile-summary-hash profile-sym)
  (let ((prof (resolve-model-profile profile-sym)))
    (if (not (object? prof))
      (hash ("profile_id" (symbol->string profile-sym))
            ("resolved" #f))
      (let ((pid    (if (.has? prof profile-id) (%sym->str-safe (.@ prof profile-id) (symbol->string profile-sym))
                        (symbol->string profile-sym)))
            (fam    (if (.has? prof family) (%sym->str-safe (.@ prof family) "unknown") "unknown"))
            (layers (cond
                     ((.has? prof n-layers) (.@ prof n-layers))
                     ((.has? prof num-layers) (.@ prof num-layers))
                     (else 0)))
            (vocab  (if (.has? prof vocab-size) (.@ prof vocab-size) 0))
            (hdim   (if (.has? prof hidden-dim) (.@ prof hidden-dim) 0))
            (dtype  (if (.has? prof weight-dtype) (%sym->str-safe (.@ prof weight-dtype) "q4-k-m") "q4-k-m"))
            (attn   (if (.has? prof attention-kind) (%sym->str-safe (.@ prof attention-kind) "gqa") "gqa"))
            (ffn    (if (.has? prof ffn-kind) (%sym->str-safe (.@ prof ffn-kind) "moe") "moe")))
        (hash ("profile_id" pid)
              ("resolved" #t)
              ("family" fam)
              ("num_layers" layers)
              ("vocab_size" vocab)
              ("hidden_dim" hdim)
              ("weight_dtype" dtype)
              ("attention_kind" attn)
              ("ffn_kind" ffn))))))

(def (dc-domain-stack-precedence-valid? (base-proto : :t)
                                        (composed-proto : :t)
                                        (cold-mutated? : :boolean)
                                        (retired-hit? : :boolean))
  => :boolean
  (and (object? base-proto)
       (object? composed-proto)
       (not cold-mutated?)
       (not retired-hit?)))

(.def DynamicConfigCodecContract.
  feature-name:           'runtime-config-dynamic-config-codec
  implementation-name:    'c4-poo-json-overlay-and-cold-slot-firewall
  zero-raw-mutex?:        #t
  zero-ffi?:              #t
  precedence-order:       '(user-case user-scheme evolution domain-base base-profile)
  (dc-compose-opt := dc-compose-opt)
  (dc-compose-domain-stack := dc-compose-domain-stack)
  (dc-normalize-json-datum-for-domain := dc-normalize-json-datum-for-domain)
  (dc-compile-scheme-layer := dc-compile-scheme-layer)
  (dc-str-split-slash := dc-str-split-slash)
  (dc-domain-stack-precedence-valid? := dc-domain-stack-precedence-valid?))

(force-object DynamicConfigCodecContract.)

(def (dynamic-config-codec-sealed?) => :boolean
  (if (and (object? DynamicConfigCodecContract.)
           (eq? (.@ DynamicConfigCodecContract. feature-name)
                'runtime-config-dynamic-config-codec)
           (eq? (.@ DynamicConfigCodecContract. zero-raw-mutex?) #t)
           (eq? (.@ DynamicConfigCodecContract. zero-ffi?) #t))
    #t
    #f))
