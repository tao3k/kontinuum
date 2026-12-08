;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Implementation of the Dynamic Configuration Interface
;;; (`Runtime.config`, `runtime/config/dynamic-config.ss`, Ceiling XXVII):
;;;
;;; Implements `Profiles.Config`'s `DynamicConfigInterfaceBase.` protocol:
;;;   1. Auto-discovers all open `ConfigDomain.` / `ConfigDomainAlias.` /
;;;      `ConfigDomainRetired.` declarations directly from a `Profiles.Config`
;;;      POO interface prototype (zero hardcoded domain sync tables).
;;;   2. Declarative value-based migration: transparently bridges `slot-aliases`
;;;      (e.g. `slice-ms -> slice-us`) and `ConfigDomainAlias.` redirects, while
;;;      failing closed with explicit diagnostics on `retired-slots` /
;;;      `ConfigDomainRetired.` tombstones and `cold-slots` (`hot-swappable?=#f`).
;;;   3. Orthogonal POO layers (`UserCase > Evolution > Scheme(.ss) > Json(.json) > Base`)
;;;      using `#f` for empty layers (zero C4 singleton diamonds), canonical
;;;      `json-proto` validation for JSON, and native Gerbil Scheme + POO
;;;      (`$computed(self, super)`, `.@`, closures) for complex `.ss` policies.
;;;   4. Syncs and watches an external `--config-dir <DIR>` folder without ever
;;;      clobbering user or Evolution leaves (`weight_reloads == 0`,
;;;      `torn_reads == 0`, `O(1)` rollback ring).
;;;
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI.

(import :std/encoding/json
        (only-in :std/misc/ports read-file-string)
        (only-in :clan/poo/object
                 .o .@ .ref .slot? .all-slots .+ .call object?
                 make-object $constant-slot-spec $computed-slot-spec)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects)

(export
  make-dynamic-config-runtime
  dynamic-config-interface
  dynamic-config-dir
  dynamic-config-domain-ids
  dynamic-config-parse-dir-interface
  dynamic-config-declared-evolution-path
  dynamic-config-sync-dir!
  dynamic-config-load-dir!
  dynamic-config-active-gen
  dynamic-config-active-proto
  dynamic-config-active-desc
  dynamic-config-with-pinned
  dynamic-config-reload-json!
  dynamic-config-reload-json-file!
  dynamic-config-reload-evolution-json!
  dynamic-config-reload-case-json!
  dynamic-config-reload-scheme!
  dynamic-config-reload-scheme-file!
  dynamic-config-eval-shadow-candidate
  dynamic-config-promote-if-gen!
  dynamic-config-rollback!
  dynamic-config-export-json-hash
  dynamic-config-export-json-string
  dynamic-config-watch-dir!
  dynamic-config-poll-watched!
  dynamic-config-telemetry
  make-dynamic-config-http-dispatch)

(def %dc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%now-us) (* (time->seconds (current-time)) 1000000.0))

(def (%file-mtime-sec path)
  (if (file-exists? path)
    (time->seconds (file-info-last-modification-time (file-info path #t)))
    -1.0))

(def (%ensure-dir! dir)
  (unless (file-exists? dir)
    (create-directory* dir)))

(def (%compose-opt base layer)
  (cond
   ((not layer) base)
   ((not base)  layer)
   (else (proto-compose layer base))))

;; Exact deterministic C3/C4 composition:
;;   UserCase > UserScheme(interface.ss) > Evolution > DomainBase(base.json) > BaseProfile
;; Human explicit overrides (`cases/` and `interface.ss`) ALWAYS outrank Evolution leaves!
(def (%compose-domain-stack base-proto jlayer slayer elayer clayer)
  (%compose-opt
    (%compose-opt
      (%compose-opt
        (%compose-opt base-proto jlayer)
        elayer)
      slayer)
    clayer))

;; ── Declarative Value-Based Migration & Cold-Slot Guard on JSON Datums ───────
;; Applies `domain.retired-slots` (fail-closed tombstone), `domain.slot-aliases`
;; (declarative value rewrite), and `domain.cold-slots` (`hot-swappable? = #f`
;; fail-closed guard when `hot-swap?` is `#t`).
(def (%normalize-json-datum-for-domain domain-obj cur-proto datum hot-swap?)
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
               (not (equal? new-val (.ref cur-proto slot-sym))))))
    (for-each
      (lambda (raw-k)
        (let* ((sym (if (symbol? raw-k) raw-k (string->symbol raw-k)))
               (val (hash-ref datum raw-k))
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
                   (xform      (cddr ali))
                   (new-val    (if (procedure? xform) (xform val) val)))
              (when (%cold-mutated? target-sym new-val)
                (error "Runtime.config: cold slot cannot be hot-swapped live"
                       (list 'slot target-sym 'hot-swappable? #f)))
              (hash-put! out (symbol->string target-sym) new-val)
              (set! notes (cons (string-append "slot-alias: " (symbol->string sym)
                                               " -> " (symbol->string target-sym))
                                notes))))
           (else
            (when (%cold-mutated? sym val)
              (error "Runtime.config: cold slot cannot be hot-swapped live"
                     (list 'slot sym 'hot-swappable? #f)))
            (hash-put! out (symbol->string sym) val)))))
      (hash-keys datum))
    (values out (reverse notes))))

;; ── Native Gerbil Scheme + POO Loader (No Toy DSL Required) ──────────────────
;; Evaluates native Scheme POO forms with `:clan/poo/object` accessors in scope.
;; Supports BOTH:
;;   1. `(poo-overlay (slot expr) ($computed slot (lambda (self super) ...)))`
;;   2. Native Scheme alist / lambda returning a POO object or slot alist:
;;      `(lambda (make-layer $const $comp) (make-layer ...))`
;;   3. Direct Scheme POO object expression producing an `object?`.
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

(def (%eval-native-scheme expr)
  (let* ((rewritten (%rewrite-poo-sexp expr))
         (fn (eval (list 'lambda
                         '(%poo-ref .ref .slot? .all-slots .+ make-object
                           make-const-slot make-comp-slot proto-compose)
                         rewritten))))
    (fn .ref .ref .slot? .all-slots .+ make-object
        (lambda (v) ($constant-slot-spec v))
        (lambda (f) ($computed-slot-spec f))
        proto-compose)))

(def (%compile-scheme-layer scheme-str)
  (let ((form (call-with-input-string scheme-str read)))
    (cond
     ((and (pair? form) (eq? (car form) 'poo-overlay))
      (let ((specs
              (map (lambda (clause)
                     (cond
                      ((and (pair? clause) (eq? (car clause) '$computed)
                            (pair? (cdr clause)) (symbol? (cadr clause)) (pair? (cddr clause)))
                       (let ((fn (%eval-native-scheme (caddr clause))))
                         (unless (procedure? fn)
                           (error "Runtime.config: $computed requires (lambda (self super) ...)" (cadr clause)))
                         (cons (cadr clause) ($computed-slot-spec fn))))
                      ((and (pair? clause) (symbol? (car clause)) (pair? (cdr clause)))
                       (cons (car clause) ($constant-slot-spec (%eval-native-scheme (cadr clause)))))
                      (else (error "Runtime.config: invalid overlay clause" clause))))
                   (cdr form))))
        (make-object slots: specs supers: '() defaults: '())))
     (else
      (let ((val (%eval-native-scheme form)))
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

;; ── Per-Domain State Vector (12 slots) ───────────────────────────────────────
;;   0: domain-id, 1: domain-obj, 2: validator-fn,
;;   3: active-snap (vector gen effective-proto desc jlayer slayer elayer clayer)
;;   4: history-ring (list of snaps, len <= max-history)
;;   5: max-history
;;   6: counters (s64vector 7):
;;        0: pinned-waves, 1: weight-reloads (==0), 2: torn-reads (==0),
;;        3: broken-activations (==0), 4: accepted-reloads, 5: rejected-reloads,
;;        6: rollbacks
;;   7: watches (list of (vector path slot-kind last-mtime))
;;   8: last-error, 9: last-swap-us, 10: migration-notes, 11: mutex

(def (make-dynamic-config-runtime
       (iface DefaultConfigInterface.)
       config-dir: (config-dir #f)
       max-history: (max-history 8))
  (let ((table (make-hash-table-eq))
        (cap   (if (fx> max-history 0) max-history 1)))
    ;; Auto-discover EVERY active ConfigDomain declared in `iface`!
    (for-each
      (lambda (did)
        (let-values (((kind canon dom _notes) (resolve-config-domain-entry iface did)))
          (when (and (eq? kind 'active) (eq? canon did))
            (let* ((base (if (.slot? dom 'base-proto) (.@ dom base-proto) #f))
                   (vfn  (or (and (.slot? dom 'validator) (.@ dom validator))
                             (if (and base (.slot? base '.to-desc))
                               (lambda (p) (.call p .to-desc))
                               (lambda (p) p))))
                   (desc (vfn base))
                   (snap (vector 1 base desc #f #f #f #f))
                   (ent  (vector did dom vfn snap (list snap) cap
                                 (make-s64vector 7 0) '() #f 0.0 '()
                                 (make-mutex did))))
              (hash-put! table did ent)))))
      (config-interface-domain-ids iface))
    ;; Runtime handle: vector(6):
    ;;   0=iface, 1=config-dir, 2=domain-table, 3=mutex,
    ;;   4=dir-interface-mtime (flonum), 5=declared-evo-paths (hash-table-eq: domain -> path)
    (vector iface config-dir table (make-mutex 'dynamic-config-rt) -1.0 (make-hash-table-eq))))

(def (dynamic-config-declared-evolution-path rt domain-id)
  (hash-get (vector-ref rt 5) domain-id))

(def (dynamic-config-interface rt) (vector-ref rt 0))
(def (dynamic-config-dir rt) (vector-ref rt 1))

(def (dynamic-config-domain-ids rt)
  (hash-keys (vector-ref rt 2)))

;; Resolve logical domain id through `Profiles.Config` declarative aliases/tombstones.
(def (%resolve-rt-domain rt domain-id)
  (let ((iface (vector-ref rt 0))
        (table (vector-ref rt 2)))
    (let-values (((kind canon obj notes) (resolve-config-domain-entry iface domain-id)))
      (cond
       ((eq? kind 'active)
        (let ((ent (hash-get table canon)))
          (unless ent (error "Runtime.config: active domain not mounted" canon))
          (values canon ent notes)))
       ((eq? kind 'retired)
        (error "Runtime.config: domain is retired (tombstone)"
               (list 'domain domain-id 'reason (.@ obj reason) 'replacement (.@ obj replacement))))
       (else
        (error "Runtime.config: unknown configuration domain" domain-id))))))

(def (dynamic-config-active-gen rt domain-id)
  (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
    (vector-ref (vector-ref ent 3) 0)))

(def (dynamic-config-active-proto rt domain-id)
  (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
    (vector-ref (vector-ref ent 3) 1)))

(def (dynamic-config-active-desc rt domain-id)
  (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
    (vector-ref (vector-ref ent 3) 2)))

(def (dynamic-config-with-pinned rt domain-id thunk)
  (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
    (let ((mu   (vector-ref ent 11))
          (ctrs (vector-ref ent 6)))
      (mutex-lock! mu)
      (let ((snap (vector-ref ent 3)))
        (s64vector-set! ctrs 0 (fx+ (s64vector-ref ctrs 0) 1))
        (mutex-unlock! mu)
        (try
          (thunk (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))
          (finally
            (mutex-lock! mu)
            (s64vector-set! ctrs 0 (fxmax 0 (fx- (s64vector-ref ctrs 0) 1)))
            (mutex-unlock! mu)))))))

(def (%update-domain-layers! rt domain-id compute-fn)
  (let ((t0 (%now-us)))
    (let-values (((_canon ent alias-notes)
                  (with-catch
                    (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                    (lambda () (%resolve-rt-domain rt domain-id)))))
      (if (not ent)
        (values #f 0 (car alias-notes))
        (let ((mu   (vector-ref ent 11))
              (ctrs (vector-ref ent 6)))
          (mutex-lock! mu)
          (let* ((dom   (vector-ref ent 1))
                 (base  (.@ dom base-proto))
                 (vfn   (vector-ref ent 2))
                 (cur   (vector-ref ent 3))
                 (cgen  (vector-ref cur 0))
                 (cj    (vector-ref cur 3))
                 (cs    (vector-ref cur 4))
                 (ce    (vector-ref cur 5))
                 (cc    (vector-ref cur 6))
                 (res
                   (with-catch
                     (lambda (e)
                       (cons 'err (call-with-output-string (lambda (p) (display-exception e p)))))
                     (lambda ()
                       (let-values (((nj ns ne nc notes) (compute-fn dom (vector-ref cur 1) cj cs ce cc)))
                         (let* ((eff  (%compose-domain-stack base nj ns ne nc))
                                (desc (vfn eff)))
                           (cons 'ok (cons (vector (fx+ cgen 1) eff desc nj ns ne nc)
                                           (append alias-notes notes)))))))))
            (if (eq? (car res) 'ok)
              (let* ((nsnap (cadr res))
                     (notes (cddr res))
                     (ngen  (vector-ref nsnap 0))
                     (cap   (vector-ref ent 5))
                     (hist  (cons nsnap (vector-ref ent 4)))
                     (trim  (let take-k ((xs hist) (k cap) (acc '()))
                              (if (or (fx<= k 0) (null? xs))
                                (reverse acc)
                                (take-k (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                     (dt-us (- (%now-us) t0)))
                (vector-set! ent 3 nsnap)
                (vector-set! ent 4 trim)
                (s64vector-set! ctrs 4 (fx+ (s64vector-ref ctrs 4) 1))
                (vector-set! ent 8 #f)
                (vector-set! ent 9 dt-us)
                (when (pair? notes)
                  (vector-set! ent 10 (append notes (vector-ref ent 10))))
                (mutex-unlock! mu)
                (values #t ngen dt-us))
              (begin
                (s64vector-set! ctrs 5 (fx+ (s64vector-ref ctrs 5) 1))
                (vector-set! ent 8 (cdr res))
                (mutex-unlock! mu)
                (values #f cgen (cdr res))))))))))

(def (%decode-json-layer-for-domain dom cur-proto json-str source hot-swap?)
  (let* ((raw-datum (string->json json-str %dc-json-read-opts)))
    (let-values (((norm-datum notes) (%normalize-json-datum-for-domain dom cur-proto raw-datum hot-swap?)))
      (values (json-proto-datum (.@ dom contract) norm-datum source: source)
              notes))))

;; Reload Layer 2 (Domain JSON)
(def (dynamic-config-reload-json! rt domain-id json-str
                                  (source "<live-json>")
                                  hot-swap?: (hot-swap? #t))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs ce cc)
      (let-values (((delta notes) (%decode-json-layer-for-domain dom cur-p json-str source hot-swap?)))
        (values (%compose-opt cj delta) cs ce cc notes)))))

(def (dynamic-config-reload-json-file! rt domain-id path hot-swap?: (hot-swap? #t))
  (if (file-exists? path)
    (dynamic-config-reload-json! rt domain-id (read-file-string path) path hot-swap?: hot-swap?)
    (values #f 0 (string-append "json file not found: " path))))

;; Reload Evolution Layer (below UserCase override, above Domain base/scheme)
(def (dynamic-config-reload-evolution-json! rt domain-id json-str (source "<evolution-json>"))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs _ce cc)
      (let-values (((elayer notes) (%decode-json-layer-for-domain dom cur-p json-str source #t)))
        (values cj cs elayer cc notes)))))

;; Reload Explicit User Case Layer (highest precedence — human operator always wins!)
(def (dynamic-config-reload-case-json! rt domain-id json-str (source "<user-case-json>"))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs ce _cc)
      (let-values (((clayer notes) (%decode-json-layer-for-domain dom cur-p json-str source #t)))
        (values cj cs ce clayer notes)))))

;; Reload Native Scheme POO Layer (`interface.ss` / live Scheme overlay)
(def (dynamic-config-reload-scheme! rt domain-id scheme-str)
  (%update-domain-layers!
    rt domain-id
    (lambda (_dom _cur-p cj cs ce cc)
      (let ((sl (%compile-scheme-layer scheme-str)))
        (values cj (%compose-opt cs sl) ce cc '())))))

(def (dynamic-config-reload-scheme-file! rt domain-id path)
  (if (file-exists? path)
    (%update-domain-layers!
      rt domain-id
      (lambda (_dom _cur-p cj _cs ce cc)
        (let ((sl (%compile-scheme-layer (read-file-string path))))
          (values cj sl ce cc '()))))
    (values #f 0 (string-append "scheme file not found: " path))))

;; Ceiling XXX (M22b): Evaluate an Evolution candidate in an isolated shadow snapshot
;; pinned to `base-gen` without mutating live traffic (`(values ok? base-gen snap-or-err)`).
(def (dynamic-config-eval-shadow-candidate rt domain-id json-patch-or-f scheme-overlay-or-f)
  (let-values (((_canon ent alias-notes)
                (with-catch
                  (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                  (lambda () (%resolve-rt-domain rt domain-id)))))
    (if (not ent)
      (values #f 0 (car alias-notes))
      (let* ((mu (vector-ref ent 11)) (dom (vector-ref ent 1))
             (base (.@ dom base-proto)) (vfn (vector-ref ent 2)))
        (mutex-lock! mu)
        (let ((cur (vector-ref ent 3)))
          (mutex-unlock! mu)
          (let ((cgen (vector-ref cur 0)) (curp (vector-ref cur 1))
                (cj (vector-ref cur 3)) (cs (vector-ref cur 4))
                (ce (vector-ref cur 5)) (cc (vector-ref cur 6)))
            (with-catch
              (lambda (e) (values #f cgen (call-with-output-string (lambda (p) (display-exception e p)))))
              (lambda ()
                (let-values (((ne _n) (if (string? json-patch-or-f)
                                        (%decode-json-layer-for-domain dom curp json-patch-or-f "<shadow-evolution-json>" #t)
                                        (values ce '()))))
                  (let* ((ns (if (string? scheme-overlay-or-f) (%compose-opt cs (%compile-scheme-layer scheme-overlay-or-f)) cs))
                         (eff (%compose-domain-stack base cj ns ne cc)))
                    (values #t cgen (vector (fx+ cgen 1) eff (vfn eff) cj ns ne cc))))))))))))

;; Ceiling XXX (M22b): Promote shadow snapshot atomically iff active gen == `expected-base-gen`.
(def (dynamic-config-promote-if-gen! rt domain-id expected-base-gen shadow-snap)
  (let ((t0 (%now-us)))
    (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
      (let ((mu (vector-ref ent 11)) (ctrs (vector-ref ent 6)))
        (mutex-lock! mu)
        (let* ((cur (vector-ref ent 3)) (cgen (vector-ref cur 0)))
          (if (not (fx= cgen expected-base-gen))
            (begin
              (s64vector-set! ctrs 5 (fx+ (s64vector-ref ctrs 5) 1))
              (mutex-unlock! mu)
              (values #f cgen 'stale-base-gen-conflict))
            (let* ((ngen (fx+ cgen 1))
                   (nsnap (vector ngen (vector-ref shadow-snap 1) (vector-ref shadow-snap 2)
                                  (vector-ref shadow-snap 3) (vector-ref shadow-snap 4)
                                  (vector-ref shadow-snap 5) (vector-ref shadow-snap 6)))
                   (trim (let take-k ((xs (cons nsnap (vector-ref ent 4))) (k (vector-ref ent 5)) (acc '()))
                           (if (or (fx<= k 0) (null? xs)) (reverse acc) (take-k (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                   (dt-us (- (%now-us) t0)))
              (vector-set! ent 3 nsnap) (vector-set! ent 4 trim)
              (s64vector-set! ctrs 4 (fx+ (s64vector-ref ctrs 4) 1))
              (vector-set! ent 8 #f) (vector-set! ent 9 dt-us)
              (mutex-unlock! mu)
              (values #t ngen dt-us))))))))

;; Instant O(1) rollback (`weight_reloads == 0`, `torn_reads == 0`)
(def (dynamic-config-rollback! rt domain-id)
  (let ((t0 (%now-us)))
    (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
      (let ((mu   (vector-ref ent 11))
            (ctrs (vector-ref ent 6)))
        (mutex-lock! mu)
        (let ((hist (vector-ref ent 4)))
          (if (and (pair? hist) (pair? (cdr hist)))
            (let* ((cur   (car hist))
                   (prev  (cadr hist))
                   (ngen  (fx+ (vector-ref cur 0) 1))
                   (rest  (vector ngen
                                  (vector-ref prev 1) (vector-ref prev 2)
                                  (vector-ref prev 3) (vector-ref prev 4)
                                  (vector-ref prev 5) (vector-ref prev 6)))
                   (cap   (vector-ref ent 5))
                   (nhist (cons rest (cons cur (cddr hist))))
                   (trim  (let take-k ((xs nhist) (k cap) (acc '()))
                            (if (or (fx<= k 0) (null? xs))
                              (reverse acc)
                              (take-k (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                   (dt-us (- (%now-us) t0)))
              (vector-set! ent 3 rest)
              (vector-set! ent 4 trim)
              (s64vector-set! ctrs 6 (fx+ (s64vector-ref ctrs 6) 1))
              (vector-set! ent 8 #f)
              (vector-set! ent 9 dt-us)
              (mutex-unlock! mu)
              (values #t ngen dt-us))
            (let ((cgen (vector-ref (vector-ref ent 3) 0)))
              (mutex-unlock! mu)
              (values #f cgen "no prior generation in rollback ring"))))))))

(def (dynamic-config-export-json-hash rt domain-id)
  (let-values (((_c ent _n) (%resolve-rt-domain rt domain-id)))
    (let* ((dom   (vector-ref ent 1))
           (proto (vector-ref (vector-ref ent 3) 1)))
      (proto->json-hash (.@ dom contract) proto))))

(def (dynamic-config-export-json-string rt domain-id)
  (json->string (dynamic-config-export-json-hash rt domain-id)))

;; ── Declarative `<config-dir>/interface.ss` Parser (Zero Rigid Folder Rules!) ─
;; Users organize `.json` and `.ss` files in ANY directory layout they want and
;; declare their bindings inside `<config-dir>/interface.ss`:
;;   (config-interface
;;     (domain serving
;;       (json      "./my-mac/serving.json")
;;       (scheme    "./my-policies/pacing.ss")
;;       (evolution "./auto/chat.json")
;;       (case      "./locks/human.json")))
;; Returns a list of `(domain-sym (kind . abs-path) ...)`.
(def (dynamic-config-parse-dir-interface dir)
  (let ((ifile (path-expand "interface.ss" dir)))
    (if (not (file-exists? ifile))
      '()
      (let ((form (call-with-input-file ifile read)))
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
                               (cons (car b) (path-expand (cadr b) dir)))
                             (cddr clause))))
                 (cons did bindings)))
             (cdr form))))))

;; Sync `.synced-domains.json`, read-only `defaults/<id>.json`, and generate a
;; starter `<config-dir>/interface.ss` ONLY if one does not already exist.
;; Zero rigid user folder constraints; NEVER overwrites user `interface.ss`!
(def (dynamic-config-sync-dir! rt (dir-override #f))
  (let ((dir (or dir-override (vector-ref rt 1))))
    (unless (and (string? dir) (fx> (string-length dir) 0))
      (error "dynamic-config-sync-dir!: no --config-dir configured"))
    (%ensure-dir! dir)
    (let ((dflt-root (path-expand "defaults" dir))
          (manifest  (make-hash-table))
          (active-ids '())
          (iface     (vector-ref rt 0)))
      (%ensure-dir! dflt-root)
      (for-each
        (lambda (did)
          (let-values (((kind canon obj _notes) (resolve-config-domain-entry iface did)))
            (cond
             ((and (eq? kind 'active) (eq? canon did))
              (set! active-ids (cons did active-ids))
              (let ((dflt (path-expand (string-append (symbol->string did) ".json") dflt-root)))
                (call-with-output-file dflt
                  (lambda (p) (display (dynamic-config-export-json-string rt did) p)))
                (hash-put! manifest (symbol->string did)
                           (hash ("kind" "active")
                                 ("schema-version" (.@ obj schema-version))))))
             ((eq? kind 'retired)
              (hash-put! manifest (symbol->string did)
                         (hash ("kind" "retired")
                               ("reason" (.@ obj reason))
                               ("replacement" (if (.@ obj replacement)
                                                (symbol->string (.@ obj replacement))
                                                #f)))))
             ((and (eq? kind 'active) (not (eq? canon did)))
              (hash-put! manifest (symbol->string did)
                         (hash ("kind" "alias")
                               ("target" (symbol->string canon))))))))
        (config-interface-domain-ids iface))
      (call-with-output-file (path-expand ".synced-domains.json" dir)
        (lambda (p) (display (json->string manifest) p)))
      ;; Generate starter declarative `<dir>/interface.ss` ONLY when absent!
      (let ((ifile (path-expand "interface.ss" dir)))
        (unless (file-exists? ifile)
          (call-with-output-file ifile
            (lambda (p)
              (display ";;; Declarative Dynamic Configuration Interface (free folder layout)\n" p)
              (display ";;; Declare any relative .json / .ss paths for each logical domain.\n" p)
              (display "(config-interface\n" p)
              (for-each
                (lambda (did)
                  (display "  (domain " p)
                  (display (symbol->string did) p)
                  (display "\n    (json \"./defaults/" p)
                  (display (symbol->string did) p)
                  (display ".json\"))\n" p))
                (reverse active-ids))
              (display ")\n" p)))))
      (vector-set! rt 1 dir)
      dir)))

;; Load all bindings declared in `<config-dir>/interface.ss` via declarative
;; `Profiles.Config` aliases/tombstones (zero hardcoded user folder assumptions!).
(def (dynamic-config-load-dir! rt (dir-override #f))
  (let ((dir (or dir-override (vector-ref rt 1)))
        (loaded 0)
        (evo-ht (vector-ref rt 5)))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile   (path-expand "interface.ss" dir))
             (entries (dynamic-config-parse-dir-interface dir)))
        (vector-set! rt 1 dir)
        (vector-set! rt 4 (%file-mtime-sec ifile))
        (for-each
          (lambda (dom-entry)
            (let ((did      (car dom-entry))
                  (bindings (cdr dom-entry)))
              ;; Record declared `(evolution "...")` target path on canonical domain
              (with-catch void
                (lambda ()
                  (let-values (((canon _ent _n) (%resolve-rt-domain rt did)))
                    (for-each
                      (lambda (b)
                        (when (eq? (car b) 'evolution)
                          (hash-put! evo-ht canon (cdr b))))
                      bindings))))
              (for-each
                (lambda (b)
                  (let ((kind (car b))
                        (path (cdr b)))
                    (when (file-exists? path)
                      (let-values (((ok? _g _i)
                                    (case kind
                                      ((json)      (dynamic-config-reload-json-file! rt did path hot-swap?: #f))
                                      ((scheme)    (dynamic-config-reload-scheme-file! rt did path))
                                      ((evolution) (dynamic-config-reload-evolution-json! rt did (read-file-string path) path))
                                      ((case)      (dynamic-config-reload-case-json! rt did (read-file-string path) path))
                                      (else (values #f 0 "unknown binding kind")))))
                        (when ok? (set! loaded (fx+ loaded 1)))))))
                bindings)))
          entries)))
    loaded))

;; Watch `<config-dir>/interface.ss` AND every file declared inside it!
(def (dynamic-config-watch-dir! rt (dir-override #f))
  (let ((dir (or dir-override (vector-ref rt 1))))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile   (path-expand "interface.ss" dir))
             (entries (dynamic-config-parse-dir-interface dir)))
        (vector-set! rt 1 dir)
        (vector-set! rt 4 (%file-mtime-sec ifile))
        ;; Clear existing watches first
        (for-each
          (lambda (did)
            (let-values (((_c ent _n) (%resolve-rt-domain rt did)))
              (let ((mu (vector-ref ent 11)))
                (mutex-lock! mu)
                (vector-set! ent 7 '())
                (mutex-unlock! mu))))
          (dynamic-config-domain-ids rt))
        ;; Attach watches strictly from declarations in `<dir>/interface.ss`
        (for-each
          (lambda (dom-entry)
            (let ((did      (car dom-entry))
                  (bindings (cdr dom-entry)))
              (with-catch void
                (lambda ()
                  (let-values (((_c ent _n) (%resolve-rt-domain rt did)))
                    (let ((mu (vector-ref ent 11)))
                      (mutex-lock! mu)
                      (vector-set! ent 7
                        (append (map (lambda (b)
                                       (vector (cdr b) (car b) (%file-mtime-sec (cdr b))))
                                     bindings)
                                (vector-ref ent 7)))
                      (mutex-unlock! mu)))))))
          entries)))
    #t))

;; Poll `<config-dir>/interface.ss` (reloading all declarations if edited!) AND
;; every declared `.json` / `.ss` file for zero-restart mtime updates.
(def (dynamic-config-poll-watched! rt)
  (let* ((dir     (vector-ref rt 1))
         (applied 0))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile (path-expand "interface.ss" dir))
             (cur-m (%file-mtime-sec ifile)))
        (when (> cur-m (vector-ref rt 4))
          (set! applied (fx+ applied (dynamic-config-load-dir! rt dir)))
          (dynamic-config-watch-dir! rt dir))))
    (for-each
      (lambda (did)
        (let-values (((_c ent _n) (%resolve-rt-domain rt did)))
          (let ((mu (vector-ref ent 11)))
            (mutex-lock! mu)
            (let ((ws (vector-ref ent 7)))
              (mutex-unlock! mu)
              (for-each
                (lambda (w)
                  (let* ((path (vector-ref w 0))
                         (kind (vector-ref w 1))
                         (prev (vector-ref w 2))
                         (cur  (%file-mtime-sec path)))
                    (when (> cur prev)
                      (vector-set! w 2 cur)
                      (let-values (((ok? _g _i)
                                    (case kind
                                      ((json)      (dynamic-config-reload-json-file! rt did path hot-swap?: #t))
                                      ((scheme)    (dynamic-config-reload-scheme-file! rt did path))
                                      ((evolution) (dynamic-config-reload-evolution-json! rt did (read-file-string path) path))
                                      ((case)      (dynamic-config-reload-case-json! rt did (read-file-string path) path))
                                      (else (values #f 0 "unknown kind")))))
                        (when ok? (set! applied (fx+ applied 1)))))))
                ws)))))
      (dynamic-config-domain-ids rt))
    applied))

(def (dynamic-config-telemetry rt domain-id)
  (let-values (((canon ent _n) (%resolve-rt-domain rt domain-id)))
    (let ((mu (vector-ref ent 11)))
      (mutex-lock! mu)
      (let* ((snap  (vector-ref ent 3))
             (hist  (vector-ref ent 4))
             (ctrs  (vector-ref ent 6))
             (lerr  (vector-ref ent 8))
             (lus   (vector-ref ent 9))
             (notes (vector-ref ent 10)))
        (mutex-unlock! mu)
        (list (cons 'domain canon)
              (cons 'active-gen (vector-ref snap 0))
              (cons 'history-len (length hist))
              (cons 'pinned-waves (s64vector-ref ctrs 0))
              (cons 'weight-reloads (s64vector-ref ctrs 1))
              (cons 'torn-reads (s64vector-ref ctrs 2))
              (cons 'broken-activations (s64vector-ref ctrs 3))
              (cons 'accepted-reloads (s64vector-ref ctrs 4))
              (cons 'rejected-reloads (s64vector-ref ctrs 5))
              (cons 'rollbacks (s64vector-ref ctrs 6))
              (cons 'last-swap-us lus)
              (cons 'last-error lerr)
              (cons 'migration-notes notes))))))

(def (%str-split-slash s)
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n)
        (reverse (if (fx> i start) (cons (substring s start i) acc) acc)))
       ((char=? (string-ref s i) #\/)
        (lp (fx+ i 1) (fx+ i 1)
            (if (fx> i start) (cons (substring s start i) acc) acc)))
       (else (lp (fx+ i 1) start acc))))))

;; Composable HTTP Admin Dispatch for `kontinuum serve --config-dir <DIR>`:
;;   - `GET  /v1/admin/config/<domain>`
;;   - `POST /v1/admin/config/<domain>/json`
;;   - `POST /v1/admin/config/<domain>/scheme`
;;   - `POST /v1/admin/config/<domain>/rollback`
;;   - `POST /v1/admin/config/sync`
(def (make-dynamic-config-http-dispatch rt)
  (lambda (method path body-str)
    (let ((segs (%str-split-slash path)))
      (cond
       ((and (string=? method "POST") (equal? segs '("v1" "admin" "config" "sync")))
        (let ((d (dynamic-config-sync-dir! rt)))
          (values 200 "application/json" (json->string (hash ("ok" #t) ("config_dir" d))))))
       ((and (fx>= (length segs) 4)
             (string=? (car segs) "v1")
             (string=? (cadr segs) "admin")
             (string=? (caddr segs) "config"))
        (let* ((did (string->symbol (cadddr segs)))
               (sub (if (fx>= (length segs) 5) (car (cddddr segs)) #f)))
          (cond
           ((and (string=? method "GET") (not sub))
            (values 200 "application/json" (dynamic-config-export-json-string rt did)))
           ((and (string=? method "POST") (equal? sub "json"))
            (let-values (((ok? gen info) (dynamic-config-reload-json! rt did body-str)))
              (values (if ok? 200 422) "application/json"
                      (json->string (hash ("ok" ok?) ("active_gen" gen)
                                          ("detail" (if ok? "json-swapped" info)))))))
           ((and (string=? method "POST") (equal? sub "scheme"))
            (let-values (((ok? gen info) (dynamic-config-reload-scheme! rt did body-str)))
              (values (if ok? 200 422) "application/json"
                      (json->string (hash ("ok" ok?) ("active_gen" gen)
                                          ("detail" (if ok? "scheme-swapped" info)))))))
           ((and (string=? method "POST") (equal? sub "rollback"))
            (let-values (((ok? gen info) (dynamic-config-rollback! rt did)))
              (values (if ok? 200 409) "application/json"
                      (json->string (hash ("ok" ok?) ("active_gen" gen)
                                          ("detail" (if ok? "rolled-back" info)))))))
           (else #f))))
       (else #f)))))
