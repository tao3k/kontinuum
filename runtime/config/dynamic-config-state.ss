;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigState
;;;
;;; Native `:std/sync/atomic` + `(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)` runtime state engine for
;;; Kontinuum's unified POO Dynamic Configuration interface (`Profiles.Config` +
;;; `Runtime.config`).
;;;
;;; Concurrency guarantees:
;;;   - Wait-free / lock-free hot-path reads (`dynamic-config-active-{gen,proto,desc}`,
;;;     `dynamic-config-with-pinned`, `dynamic-config-eval-shadow-candidate`) via
;;;     `:std/sync/atomic` `atomic-box` acquire loads and `atomic-fxbox` actor pinning.
;;;   - Exception-safe serialized writers via `(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)`
;;;     (`with-owned-mutex-wait`) — ZERO raw mutex locking, zero lock abandonment.
;;;   - Atomic base-generation CAS shadow promotion and `O(1)` bounded rollback ring.
;;;   - First-class `models` domain catalog queries bridged to `ModelProfileCatalog`.
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :std/misc/ports read-file-string)
        (only-in :clan/poo/object .@ .call .slot? object? force-object)
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile)
        "config-guard.ss"
        "dynamic-config-codec.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-read-file-string))

(export
  (struct-out dc-domain-entry)
  (struct-out dc-runtime)
  dynamic-config-runtime?
  make-dynamic-config-runtime
  dynamic-config-interface
  dynamic-config-dir
  dynamic-config-set-dir!
  dynamic-config-dir-interface-mtime
  dynamic-config-set-dir-interface-mtime!
  dynamic-config-domain-ids
  dynamic-config-domain-active?
  dynamic-config-declared-evolution-path
  dynamic-config-set-declared-evolution-path!
  dc-resolve-rt-domain
  dc-entry-watches
  dc-entry-set-watches!
  dynamic-config-active-snapshot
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
  dynamic-config-telemetry
  dynamic-config-active-model-profiles
  dynamic-config-default-model-id
  dynamic-config-active-model-catalog-hash)

;; Per-domain atomic snapshot & guarded history state.
;; Immutable snapshot vector layout: `#(gen effective-proto desc jlayer slayer elayer clayer)`
(defstruct dc-domain-entry
  (domain-id
   domain-obj
   validator-fn
   active-snap-ab
   history-ring
   max-history
   pinned-actors-af
   weight-reloads-af
   torn-reads-af
   broken-activations-af
   accepted-reloads-af
   rejected-reloads-af
   rollbacks-af
   watches-ab
   last-error-ab
   last-swap-us-ab
   migration-notes-ab
   write-mutex)
  transparent: #t)

(defstruct dc-runtime
  (iface
   config-dir-ab
   domain-table
   dir-mutex
   dir-iface-mtime-ab
   declared-evo-paths)
  transparent: #t)

(def (dynamic-config-runtime? x) => :boolean
  (dc-runtime? x))

(def (%force-if-poo obj)
  ;; Eagerly materialize lazy POO slot table before publishing across concurrent worker threads.
  (when (object? obj) (force-object obj))
  obj)

(def (%trim-history xs cap)
  (let lp ((cur xs) (k cap) (acc '()))
    (if (or (fx<= k 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%saturating-fxbox-dec! af)
  (let lp ()
    (let ((cur (atomic-fxbox-ref af (memory-order acquire))))
      (if (fx<= cur 0)
        0
        (let ((nxt (fx- cur 1)))
          (if (fx= (atomic-fxbox-compare-and-swap! af cur nxt) cur)
            nxt
            (lp)))))))

(def (make-dynamic-config-runtime
       (iface DefaultConfigInterface.)
       config-dir: (config-dir #f)
       max-history: (max-history 8))
  (let ((table (make-hash-table-eq))
        (cap   (if (fx> max-history 0) max-history 1)))
    ;; Auto-discover every active ConfigDomain declared in `iface` (including `models`).
    (for-each
      (lambda (did)
        (let-values (((kind canon dom _notes) (resolve-config-domain-entry iface did)))
          (when (and (eq? kind 'active) (eq? canon did))
            (let* ((base (%force-if-poo (if (.slot? dom 'base-proto) (.@ dom base-proto) #f)))
                   (vfn  (or (and (.slot? dom 'validator) (.@ dom validator))
                             (if (and base (.slot? base '.to-desc))
                               (lambda (p) (.call p .to-desc))
                               (lambda (p) p))))
                   (desc (vfn base))
                   (snap (vector 1 base desc #f #f #f #f))
                   (ent  (make-dc-domain-entry
                           did dom vfn
                           (make-atomic-box snap)
                           (list snap) cap
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-box '())
                           (make-atomic-box #f)
                           (make-atomic-box 0.0)
                           (make-atomic-box '())
                           (make-completion-fifo-gate (if (symbol? did) did 'dc-domain)))))
              (hash-put! table did ent)))))
      (config-interface-domain-ids iface))
    (make-dc-runtime
      iface
      (make-atomic-box config-dir)
      table
      (make-completion-fifo-gate 'dynamic-config-rt)
      (make-atomic-box -1.0)
      (make-hash-table-eq))))

(def (dynamic-config-interface rt)
  (dc-runtime-iface rt))

(def (dynamic-config-dir rt)
  (atomic-box-ref (dc-runtime-config-dir-ab rt) (memory-order acquire)))

(def (dynamic-config-set-dir! rt dir)
  (atomic-box-set! (dc-runtime-config-dir-ab rt) dir (memory-order release)))

(def (dynamic-config-dir-interface-mtime rt)
  (atomic-box-ref (dc-runtime-dir-iface-mtime-ab rt) (memory-order acquire)))

(def (dynamic-config-set-dir-interface-mtime! rt mtime)
  (atomic-box-set! (dc-runtime-dir-iface-mtime-ab rt) mtime (memory-order release)))

(def (dynamic-config-domain-ids rt)
  (hash-keys (dc-runtime-domain-table rt)))

(def (dynamic-config-declared-evolution-path rt domain-id)
  (with-completion-fifo-gate (dc-runtime-dir-mutex rt)
    (hash-get (dc-runtime-declared-evo-paths rt) domain-id)))

(def (dynamic-config-set-declared-evolution-path! rt domain-id path)
  (with-completion-fifo-gate (dc-runtime-dir-mutex rt)
    (hash-put! (dc-runtime-declared-evo-paths rt) domain-id path)))

;; Resolve logical domain id through `Profiles.Config` declarative aliases/tombstones.
;; Active canonical domains mounted in `table` resolve in O(1) with zero POO reflection.
(def (dc-resolve-rt-domain rt domain-id)
  (let* ((table  (dc-runtime-domain-table rt))
         (direct (hash-get table domain-id)))
    (if direct
      (values domain-id direct '())
      (let ((iface (dc-runtime-iface rt)))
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
            (error "Runtime.config: unknown configuration domain" domain-id))))))))

(def (dc-entry-watches ent)
  (atomic-box-ref (dc-domain-entry-watches-ab ent) (memory-order acquire)))

(def (dc-entry-set-watches! ent ws)
  (atomic-box-set! (dc-domain-entry-watches-ab ent) ws (memory-order release)))

;; Unexported module-private seal binding shadow candidates to `(rt, domain, base-gen)`.
(def %shadow-snap-seal (list 'dynamic-config-shadow-seal))

;; Wait-free acquire reads of the immutable active snapshot (ZERO mutex locking!).
(def (dynamic-config-active-snapshot rt domain-id)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (let ((snap (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire))))
      (vector (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2)))))

(def (dynamic-config-active-gen rt domain-id)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (vector-ref (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)) 0)))

(def (dynamic-config-active-proto rt domain-id)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (vector-ref (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)) 1)))

(def (dynamic-config-active-desc rt domain-id)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (vector-ref (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)) 2)))

;; Wait-free pinned snapshot execution: zero mutex acquisition on the read hot path!
(def (dynamic-config-with-pinned rt domain-id thunk)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (let ((paf (dc-domain-entry-pinned-actors-af ent)))
      (atomic-fxbox-fetch-add! paf 1 (memory-order acquire-release))
      (let ((snap (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire))))
        (try
          (thunk (vector-ref snap 0) (vector-ref snap 1) (vector-ref snap 2))
          (finally
            (%saturating-fxbox-dec! paf)))))))

;; Exception-safe serialized writer via `completion-fifo-gate` (`with-completion-fifo-gate`).
(def (%update-domain-layers! rt domain-id compute-fn (hot-swap? #t))
  (let ((t0 (dc-now-us)))
    (let-values (((_canon ent alias-notes)
                  (with-catch
                    (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                    (lambda () (dc-resolve-rt-domain rt domain-id)))))
      (if (not ent)
        (values #f 0 (car alias-notes))
        (with-completion-fifo-gate (dc-domain-entry-write-mutex ent)
          (let* ((dom   (dc-domain-entry-domain-obj ent))
                 (base  (.@ dom base-proto))
                 (vfn   (dc-domain-entry-validator-fn ent))
                 (cur   (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)))
                 (cgen  (vector-ref cur 0))
                 (curp  (vector-ref cur 1))
                 (cj    (vector-ref cur 3))
                 (cs    (vector-ref cur 4))
                 (ce    (vector-ref cur 5))
                 (cc    (vector-ref cur 6))
                 (res
                   (with-catch
                     (lambda (e)
                       (cons 'err (call-with-output-string (lambda (p) (display-exception e p)))))
                     (lambda ()
                       (let-values (((nj ns ne nc notes) (compute-fn dom curp cj cs ce cc)))
                         (let* ((eff (%force-if-poo (dc-compose-domain-stack base nj ns ne nc))))
                           (config-verify-cold-slots-immutable! dom curp eff hot-swap?)
                           (let ((desc (vfn eff)))
                             (cons 'ok (cons (vector (fx+ cgen 1) eff desc nj ns ne nc)
                                             (append alias-notes notes))))))))))
            (if (eq? (car res) 'ok)
              (let* ((nsnap (cadr res))
                     (notes (cddr res))
                     (ngen  (vector-ref nsnap 0))
                     (cap   (dc-domain-entry-max-history ent))
                     (trim  (%trim-history (cons nsnap (dc-domain-entry-history-ring ent)) cap))
                     (dt-us (- (dc-now-us) t0)))
                (set! (dc-domain-entry-history-ring ent) trim)
                (atomic-box-set! (dc-domain-entry-active-snap-ab ent) nsnap (memory-order release))
                (atomic-fxbox-fetch-add! (dc-domain-entry-accepted-reloads-af ent) 1 (memory-order relaxed))
                (atomic-box-set! (dc-domain-entry-last-error-ab ent) #f (memory-order release))
                (atomic-box-set! (dc-domain-entry-last-swap-us-ab ent) dt-us (memory-order release))
                (when (pair? notes)
                  (let ((prev (atomic-box-ref (dc-domain-entry-migration-notes-ab ent) (memory-order acquire))))
                    (atomic-box-set! (dc-domain-entry-migration-notes-ab ent)
                                     (append notes prev) (memory-order release))))
                (values #t ngen dt-us))
              (begin
                (atomic-fxbox-fetch-add! (dc-domain-entry-rejected-reloads-af ent) 1 (memory-order relaxed))
                (atomic-box-set! (dc-domain-entry-last-error-ab ent) (cdr res) (memory-order release))
                (values #f cgen (cdr res))))))))))

;; Reload Layer 2 (Domain JSON)
(def (dynamic-config-reload-json! rt domain-id json-str
                                  (source "<live-json>")
                                  hot-swap?: (hot-swap? #t))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs ce cc)
      (let-values (((delta notes) (dc-decode-json-layer-for-domain dom cur-p json-str source hot-swap?)))
        (values (dc-compose-opt cj delta) cs ce cc notes)))
    hot-swap?))

(def (dynamic-config-reload-json-file! rt domain-id path hot-swap?: (hot-swap? #t))
  (if (host-storage-file-exists? path)
    (dynamic-config-reload-json! rt domain-id (host-storage-read-file-string path) path hot-swap?: hot-swap?)
    (values #f 0 (string-append "json file not found: " path))))

;; Reload Evolution Layer (below UserCase override, above Domain base/scheme)
(def (dynamic-config-reload-evolution-json! rt domain-id json-str (source "<evolution-json>"))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs _ce cc)
      (let-values (((elayer notes) (dc-decode-json-layer-for-domain dom cur-p json-str source #t)))
        (values cj cs elayer cc notes)))
    #t))

;; Reload Explicit User Case Layer (highest precedence — operator always wins!)
(def (dynamic-config-reload-case-json! rt domain-id json-str (source "<user-case-json>"))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom cur-p cj cs ce _cc)
      (let-values (((clayer notes) (dc-decode-json-layer-for-domain dom cur-p json-str source #t)))
        (values cj cs ce clayer notes)))
    #t))

;; Reload Native Scheme POO Layer (`interface.ss` / live Scheme overlay)
(def (dynamic-config-reload-scheme! rt domain-id scheme-str hot-swap?: (hot-swap? #t))
  (%update-domain-layers!
    rt domain-id
    (lambda (dom _cur-p cj cs ce cc)
      (let ((sl (dc-compile-scheme-layer scheme-str)))
        (config-verify-scheme-layer-retired! dom sl)
        (values cj (dc-compose-opt cs sl) ce cc '())))
    hot-swap?))

(def (dynamic-config-reload-scheme-file! rt domain-id path hot-swap?: (hot-swap? #t))
  (if (host-storage-file-exists? path)
    (%update-domain-layers!
      rt domain-id
      (lambda (dom _cur-p cj _cs ce cc)
        (let ((sl (dc-compile-scheme-layer (host-storage-read-file-string path))))
          (config-verify-scheme-layer-retired! dom sl)
          (values cj sl ce cc '())))
      hot-swap?)
    (values #f 0 (string-append "scheme file not found: " path))))

;; Evaluate an Evolution candidate in an isolated shadow snapshot sealed to
;; `(rt, canonical-domain, base-gen)` without mutating live traffic.
(def (dynamic-config-eval-shadow-candidate rt domain-id json-patch-or-f scheme-overlay-or-f)
  (let-values (((canon ent alias-notes)
                (with-catch
                  (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                  (lambda () (dc-resolve-rt-domain rt domain-id)))))
    (if (not ent)
      (values #f 0 (car alias-notes))
      (let* ((dom  (dc-domain-entry-domain-obj ent))
             (base (.@ dom base-proto))
             (vfn  (dc-domain-entry-validator-fn ent))
             (cur  (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)))
             (cgen (vector-ref cur 0))
             (curp (vector-ref cur 1))
             (cj   (vector-ref cur 3))
             (cs   (vector-ref cur 4))
             (ce   (vector-ref cur 5))
             (cc   (vector-ref cur 6)))
        (with-catch
          (lambda (e) (values #f cgen (call-with-output-string (lambda (p) (display-exception e p)))))
          (lambda ()
            (let-values (((ne _n) (if (string? json-patch-or-f)
                                    (dc-decode-json-layer-for-domain dom curp json-patch-or-f "<shadow-evolution-json>" #t)
                                    (values ce '()))))
              (let* ((sl  (if (string? scheme-overlay-or-f)
                            (let ((compiled (dc-compile-scheme-layer scheme-overlay-or-f)))
                              (config-verify-scheme-layer-retired! dom compiled)
                              compiled)
                            #f))
                     (ns  (if sl (dc-compose-opt cs sl) cs))
                     (eff (%force-if-poo (dc-compose-domain-stack base cj ns ne cc))))
                (config-verify-cold-slots-immutable! dom curp eff #t)
                (values #t cgen
                        (vector (fx+ cgen 1) eff (vfn eff) cj ns ne cc
                                %shadow-snap-seal canon cgen rt))))))))))

;; Promote a sealed shadow snapshot atomically iff seal, runtime, domain, base-gen,
;; and post-composition cold-slot invariants all verify.
(def (dynamic-config-promote-if-gen! rt domain-id expected-base-gen shadow-snap)
  (let ((t0 (dc-now-us)))
    (let-values (((canon ent alias-notes)
                  (with-catch
                    (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                    (lambda () (dc-resolve-rt-domain rt domain-id)))))
      (if (not ent)
        (values #f 0 (car alias-notes))
        (with-completion-fifo-gate (dc-domain-entry-write-mutex ent)
          (let* ((dom  (dc-domain-entry-domain-obj ent))
                 (cur  (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)))
                 (cgen (vector-ref cur 0))
                 (curp (vector-ref cur 1)))
            (cond
             ((not (and (vector? shadow-snap)
                        (fx>= (vector-length shadow-snap) 11)
                        (eq? (vector-ref shadow-snap 7) %shadow-snap-seal)
                        (eq? (vector-ref shadow-snap 10) rt)
                        (eq? (vector-ref shadow-snap 8) canon)))
              (atomic-fxbox-fetch-add! (dc-domain-entry-rejected-reloads-af ent) 1 (memory-order relaxed))
              (values #f cgen 'invalid-or-forged-shadow-snapshot))
             ((not (and (fixnum? expected-base-gen)
                        (fx= (vector-ref shadow-snap 9) expected-base-gen)
                        (fx= cgen expected-base-gen)))
              (atomic-fxbox-fetch-add! (dc-domain-entry-rejected-reloads-af ent) 1 (memory-order relaxed))
              (values #f cgen 'stale-base-gen-conflict))
             (else
              (let ((cold-err
                      (with-catch
                        (lambda (e) (call-with-output-string (lambda (p) (display-exception e p))))
                        (lambda ()
                          (config-verify-cold-slots-immutable! dom curp (vector-ref shadow-snap 1) #t)
                          #f))))
                (if cold-err
                  (begin
                    (atomic-fxbox-fetch-add! (dc-domain-entry-rejected-reloads-af ent) 1 (memory-order relaxed))
                    (atomic-box-set! (dc-domain-entry-last-error-ab ent) cold-err (memory-order release))
                    (values #f cgen cold-err))
                  (let* ((ngen  (fx+ cgen 1))
                         (eff   (%force-if-poo (vector-ref shadow-snap 1)))
                         (nsnap (vector ngen eff (vector-ref shadow-snap 2)
                                        (vector-ref shadow-snap 3) (vector-ref shadow-snap 4)
                                        (vector-ref shadow-snap 5) (vector-ref shadow-snap 6)))
                         (trim  (%trim-history (cons nsnap (dc-domain-entry-history-ring ent))
                                               (dc-domain-entry-max-history ent)))
                         (dt-us (- (dc-now-us) t0)))
                    (set! (dc-domain-entry-history-ring ent) trim)
                    (atomic-box-set! (dc-domain-entry-active-snap-ab ent) nsnap (memory-order release))
                    (atomic-fxbox-fetch-add! (dc-domain-entry-accepted-reloads-af ent) 1 (memory-order relaxed))
                    (atomic-box-set! (dc-domain-entry-last-error-ab ent) #f (memory-order release))
                    (atomic-box-set! (dc-domain-entry-last-swap-us-ab ent) dt-us (memory-order release))
                    (values #t ngen dt-us))))))))))))

;; Instant non-resurrecting O(1) rollback (`weight-reloads == 0`, `torn-reads == 0`):
;; pops the discarded bad head instead of pushing it back onto the ring.
(def (dynamic-config-rollback! rt domain-id)
  (let ((t0 (dc-now-us)))
    (let-values (((_c ent alias-notes)
                  (with-catch
                    (lambda (e) (values #f #f (list (call-with-output-string (lambda (p) (display-exception e p))))))
                    (lambda () (dc-resolve-rt-domain rt domain-id)))))
      (if (not ent)
        (values #f 0 (car alias-notes))
        (with-completion-fifo-gate (dc-domain-entry-write-mutex ent)
          (let ((hist (dc-domain-entry-history-ring ent)))
            (if (and (pair? hist) (pair? (cdr hist)))
              (let* ((cur   (car hist))
                     (prev  (cadr hist))
                     (ngen  (fx+ (vector-ref cur 0) 1))
                     (eff   (%force-if-poo (vector-ref prev 1)))
                     (rest  (vector ngen
                                    eff (vector-ref prev 2)
                                    (vector-ref prev 3) (vector-ref prev 4)
                                    (vector-ref prev 5) (vector-ref prev 6)))
                     (trim  (%trim-history (cons rest (cddr hist))
                                           (dc-domain-entry-max-history ent)))
                     (dt-us (- (dc-now-us) t0)))
                (set! (dc-domain-entry-history-ring ent) trim)
                (atomic-box-set! (dc-domain-entry-active-snap-ab ent) rest (memory-order release))
                (atomic-fxbox-fetch-add! (dc-domain-entry-rollbacks-af ent) 1 (memory-order relaxed))
                (atomic-box-set! (dc-domain-entry-last-error-ab ent) #f (memory-order release))
                (atomic-box-set! (dc-domain-entry-last-swap-us-ab ent) dt-us (memory-order release))
                (values #t ngen dt-us))
              (let ((cgen (vector-ref (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)) 0)))
                (values #f cgen "no prior generation in rollback ring")))))))))

(def (dynamic-config-domain-active? rt domain-id) => :boolean
  (let ((table (dc-runtime-domain-table rt)))
    (if (hash-get table domain-id)
      #t
      (let-values (((kind canon _obj _notes) (resolve-config-domain-entry (dc-runtime-iface rt) domain-id)))
        (and (eq? kind 'active) (hash-key? table canon))))))

(def (dynamic-config-telemetry rt domain-id)
  (let-values (((canon ent _n) (dc-resolve-rt-domain rt domain-id)))
    (let ((hist-len (with-completion-fifo-gate (dc-domain-entry-write-mutex ent)
                      (length (dc-domain-entry-history-ring ent))))
          (snap     (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire)))
          (lerr     (atomic-box-ref (dc-domain-entry-last-error-ab ent) (memory-order acquire)))
          (lus      (atomic-box-ref (dc-domain-entry-last-swap-us-ab ent) (memory-order acquire)))
          (notes    (atomic-box-ref (dc-domain-entry-migration-notes-ab ent) (memory-order acquire))))
      (list (cons 'domain canon)
            (cons 'active-gen (vector-ref snap 0))
            (cons 'history-len hist-len)
            (cons 'pinned-waves (atomic-fxbox-ref (dc-domain-entry-pinned-actors-af ent) (memory-order acquire)))
            (cons 'weight-reloads (atomic-fxbox-ref (dc-domain-entry-weight-reloads-af ent) (memory-order acquire)))
            (cons 'torn-reads (atomic-fxbox-ref (dc-domain-entry-torn-reads-af ent) (memory-order acquire)))
            (cons 'broken-activations (atomic-fxbox-ref (dc-domain-entry-broken-activations-af ent) (memory-order acquire)))
            (cons 'accepted-reloads (atomic-fxbox-ref (dc-domain-entry-accepted-reloads-af ent) (memory-order acquire)))
            (cons 'rejected-reloads (atomic-fxbox-ref (dc-domain-entry-rejected-reloads-af ent) (memory-order acquire)))
            (cons 'rollbacks (atomic-fxbox-ref (dc-domain-entry-rollbacks-af ent) (memory-order acquire)))
            (cons 'last-swap-us lus)
            (cons 'last-error lerr)
            (cons 'migration-notes notes)))))

;; High-level wait-free queries over the unified `models` Dynamic Configuration domain.
(def (dynamic-config-active-model-profiles rt)
  (let ((desc (dynamic-config-active-desc rt 'models)))
    (if (model-catalog-desc? desc)
      (map (lambda (pid) (cons pid (resolve-model-profile pid)))
           (model-catalog-desc-active-profile-ids desc))
      '())))

(def (dynamic-config-default-model-id rt)
  (let ((desc (dynamic-config-active-desc rt 'models)))
    (if (model-catalog-desc? desc)
      (model-catalog-desc-default-model-id desc)
      #f)))

(def (dynamic-config-active-model-catalog-hash rt)
  (let* ((gen  (dynamic-config-active-gen rt 'models))
         (desc (dynamic-config-active-desc rt 'models)))
    (if (model-catalog-desc? desc)
      (hash ("domain" "models")
            ("active_gen" gen)
            ("default_model_id" (model-catalog-desc-default-model-id desc))
            ("fallback_profile_id" (symbol->string (model-catalog-desc-fallback-profile-id desc)))
            ("max_active_models" (model-catalog-desc-max-active-models desc))
            ("allow_dynamic_profile_load" (model-catalog-desc-allow-dynamic-profile-load desc))
            ("routing_policy" (symbol->string (model-catalog-desc-routing-policy desc)))
            ("cold_footprint"
             (hash ("pinned_weight_dtype" (symbol->string (model-catalog-desc-pinned-weight-dtype desc)))
                   ("weight_arena_mode" (symbol->string (model-catalog-desc-weight-arena-mode desc)))
                   ("kv_page_layout" (symbol->string (model-catalog-desc-kv-page-layout desc)))))
            ("active_profiles"
             (map dc-model-profile-summary-hash (model-catalog-desc-active-profile-ids desc))))
      (hash ("domain" "models") ("active_gen" gen) ("active_profiles" '())))))
