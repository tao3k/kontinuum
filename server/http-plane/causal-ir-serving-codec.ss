;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   CausalIrServingCodec
;;;
;;; Pure JSON/Causal-IR parsing, fail-closed request payload bounds &
;;; bi-temporal interval firewall, string/KV extraction, world mutation
;;; application, and certified proof digest formatting.
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO raw mutex calls.

(import :std/format
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/server/wire/http-json)

(export
  +cir-max-facts+
  +cir-max-retractions+
  +cir-max-rules+
  +cir-max-constraints+
  +cir-max-actions+
  +cir-max-belief-worlds+
  +cir-max-safety-floor+
  +cir-max-prose-chars+
  +cir-min-render-tokens+
  +cir-max-render-tokens+
  +cir-max-kv-int-digits+
  cir-precond-kind-known?
  causal-ir-serving-codec-sealed?
  cir-sym
  cir-kleene-val
  cir-int
  cir-finite-nonneg-real
  cir-clamp-render-tokens
  cir-parse-fact-pair
  cir-parse-precond
  cir-parse-alist-num
  cir-parse-action
  cir-toks-lcp
  cir-toks-prefix?
  cir-str-find-ci
  cir-str-contains-ci?
  cir-extract-kv-int
  cir-extract-user-prose
  cir-compact-proof-digest
  cir-certified-sse-header
  causal-ir-validate-request-bounds
  cir-apply-world-mutations!
  causal-ir-world-telemetry-hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +cir-max-facts+          256)
(def +cir-max-retractions+    256)
(def +cir-max-rules+          128)
(def +cir-max-constraints+    256)
(def +cir-max-actions+        128)
(def +cir-max-belief-worlds+   64)
(def +cir-max-safety-floor+    64)
(def +cir-max-prose-chars+  16384)
(def +cir-min-render-tokens+   12)
(def +cir-max-render-tokens+   32)
(def +cir-max-kv-int-digits+   15)

;; Load-time immutable O(1) lookup tables for lock-free multicore serving hot paths.
(def +cir-kleene-string-lut+
  (let ((ht (make-hash-table)))
    (hash-put! ht "true" 'true)
    (hash-put! ht "false" 'false)
    (hash-put! ht "unknown" 'unknown)
    ht))

(def +cir-valid-precond-kinds+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (k) (hash-put! ht k #t))
      '(fact= derived no-open resource>= resource<= resource=))
    ht))

(def (cir-precond-kind-known? k) => :boolean
  (and (symbol? k) (hash-ref +cir-valid-precond-kinds+ k #f) #t))

(def (causal-ir-serving-codec-sealed?) => :boolean
  (and (fx= (hash-length +cir-kleene-string-lut+) 3)
       (fx= (hash-length +cir-valid-precond-kinds+) 6)
       (cir-precond-kind-known? 'fact=)
       (cir-precond-kind-known? 'resource>=)))

(def (cir-sym x (fallback 'unknown))
  (cond
    ((symbol? x) x)
    ((and (string? x) (fx> (string-length x) 0)) (string->symbol x))
    (else fallback)))

(def (cir-kleene-val x)
  (cond
    ((eq? x #t) 'true)
    ((eq? x #f) 'false)
    ((symbol? x) x)
    ((string? x)
     (or (hash-ref +cir-kleene-string-lut+ x #f)
         (if (fx> (string-length x) 0) (string->symbol x) 'unknown)))
    (else x)))

(def (cir-int x (default 0))
  (if (and (integer? x) (exact? x)) x default))

(def (cir-finite-nonneg-real x (default 0.0))
  (if (and (real? x) (finite? x) (>= x 0.0)) x default))

(def (%cir-finite-real x (default 0.0))
  (if (and (real? x) (finite? x)) x default))

(def (cir-clamp-render-tokens (max-toks : :fixnum)) => :fixnum
  (fxmax +cir-min-render-tokens+ (fxmin +cir-max-render-tokens+ max-toks)))

(def (cir-parse-fact-pair x)
  (cond
    ((and (pair? x) (pair? (cdr x)))
     (cons (cir-sym (car x)) (cir-sym (cadr x))))
    ((hash-table? x)
     (cons (cir-sym (json-get x "subject")) (cir-sym (json-get x "pred"))))
    (else #f)))

(def (cir-parse-precond x)
  (cond
    ((and (hash-table? x) (string? (json-get x "kind")))
     (let ((k (cir-sym (json-get x "kind"))))
       (case k
         ((fact=)
          (list 'fact= (cir-sym (json-get x "subject")) (cir-sym (json-get x "pred"))
                (cir-kleene-val (json-get x "val"))))
         ((derived)
          (list 'derived (cir-sym (json-get x "subject")) (cir-sym (json-get x "pred"))))
         ((no-open)
          (let ((ok (json-get x "key")))
            (list 'no-open (if (list? ok) (map cir-sym ok) (cir-sym ok)))))
         ((resource>= resource<= resource=)
          (list k (cir-sym (json-get x "resource")) (%cir-finite-real (json-get x "val") 0)))
         (else (list 'unknown-precond k)))))
    (else (list 'unknown-precond x))))

(def (cir-parse-alist-num x)
  (if (not (hash-table? x))
    '()
    (let ((out '()))
      (hash-for-each
        (lambda (k v)
          (when (and (real? v) (finite? v))
            (set! out (cons (cons (cir-sym k) v) out))))
        x)
      out)))

(def (cir-parse-action h)
  (if (not (hash-table? h))
    #f
    (let* ((id    (cir-sym (json-get h "id") 'unnamed-action))
           (raw-l (json-get h "label"))
           (lbl   (if (string? raw-l) raw-l (symbol->string id)))
           (rf    (let ((xs (json-get h "read_facts")))
                    (if (list? xs) (filter pair? (map cir-parse-fact-pair xs)) '())))
           (wf    (let ((xs (json-get h "write_facts")))
                    (if (list? xs) (filter pair? (map cir-parse-fact-pair xs)) '())))
           (pre   (let ((xs (json-get h "preconds")))
                    (if (list? xs) (map cir-parse-precond xs) '())))
           (rd    (cir-parse-alist-num (json-get h "resource_deltas")))
           (mp    (cir-parse-alist-num (json-get h "min_post_resources")))
           (eg    (cir-finite-nonneg-real (json-get h "egress_cost") 0.0))
           (cost  (cir-finite-nonneg-real (json-get h "cost") 1.0)))
      (make-causal-action id lbl rf wf pre rd mp eg '() cost))))

(def (cir-toks-lcp a b)
  (let lp ((x a) (y b) (acc '()))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y)))
      (lp (cdr x) (cdr y) (cons (car x) acc))
      (reverse acc))))

(def (cir-toks-prefix? pfx full)
  (let lp ((a pfx) (b full))
    (cond ((null? a) #t) ((null? b) #f) ((fx= (car a) (car b)) (lp (cdr a) (cdr b))) (else #f))))

(def (%ascii-fold-lower (c : :char)) => :fixnum
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (fx+ code 32)
      code)))

;; Zero-allocation case-insensitive substring scanner (eliminates dual heap downcase copies).
(def (cir-str-find-ci (hay : :string) (needle : :string))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let ((limit (fx- hlen nlen)))
        (let lp ((i 0))
          (cond
            ((fx> i limit) #f)
            ((let eq? ((j 0))
               (cond ((fx>= j nlen) #t)
                     ((fx= (%ascii-fold-lower (string-ref hay (fx+ i j)))
                           (%ascii-fold-lower (string-ref needle j)))
                      (eq? (fx+ j 1)))
                     (else #f)))
             i)
            (else (lp (fx+ i 1)))))))))

(def (cir-str-contains-ci? (hay : :string) (needle : :string)) => :boolean
  (and (cir-str-find-ci hay needle) #t))

(def (cir-extract-kv-int (s : :string) (key-eq : :string))
  (let ((idx (cir-str-find-ci s key-eq)))
    (if (not idx)
      #f
      (let ((start (fx+ idx (string-length key-eq)))
            (n (string-length s)))
        (let lp ((i start) (acc 0) (digs 0))
          (if (and (fx< i n) (char>=? (string-ref s i) #\0) (char<=? (string-ref s i) #\9))
            (if (fx>= digs +cir-max-kv-int-digits+)
              #f
              (lp (fx+ i 1)
                  (fx+ (fx* acc 10) (fx- (char->integer (string-ref s i)) 48))
                  (fx+ digs 1)))
            (if (fx> digs 0) acc #f)))))))

(def (cir-extract-user-prose obj)
  (let ((msgs (and (hash-table? obj) (json-get obj "messages")))
        (rawp (and (hash-table? obj) (json-get obj "prompt"))))
    (cond
      ((and (list? msgs) (pair? msgs))
       ;; Zero-allocation tail walk instead of O(N) list reversal.
       (let* ((last-m (let lp ((xs msgs))
                        (if (null? (cdr xs)) (car xs) (lp (cdr xs)))))
              (content (and (hash-table? last-m) (json-get last-m "content"))))
         (if (string? content) content "")))
      ((string? rawp) rawp)
      (else ""))))

(def (cir-compact-proof-digest (plan : causal-dag-plan))
  (let ((first-tier (if (pair? (causal-dag-plan-waves plan)) (car (causal-dag-plan-waves plan)) '()))
        (pruned-ids (map car (causal-dag-plan-conflict-set plan))))
    (format "EXECUTE_FIRST=%a | FORBIDDEN_REJECTED=%a" first-tier pruned-ids)))

(def (cir-certified-sse-header (plan : causal-dag-plan))
  (let ((first-tier (if (pair? (causal-dag-plan-waves plan)) (car (causal-dag-plan-waves plan)) '())))
    (format "[CERTIFIED-DAG epoch=%a] First tier: %a | Pruned UNSAT: %a\nRationale: "
            (causal-dag-plan-bound-world-epoch plan)
            first-tier
            (length (causal-dag-plan-conflict-set plan)))))

;; Single-pass early-exit count + bi-temporal interval monotonicity check.
;; Returns 'ok, 'overflow, or 'inverted without traversing past max-len.
(def (%cir-check-list-and-intervals xs (max-len : :fixnum))
  (let lp ((rest xs) (cnt 0))
    (cond
      ((null? rest) 'ok)
      ((fx>= cnt max-len) 'overflow)
      ((hash-table? (car rest))
       (let ((vs (cir-int (json-get (car rest) "vt_start") 0))
             (ve (cir-int (json-get (car rest) "vt_end") 10000)))
         (if (<= vs ve) (lp (cdr rest) (fx+ cnt 1)) 'inverted)))
      (else (lp (cdr rest) (fx+ cnt 1))))))

(def (%cir-list-exceeds? xs (max-len : :fixnum)) => :boolean
  (if (let lp ((rest xs) (cnt 0))
        (cond
          ((null? rest) #f)
          ((fx>= cnt max-len) #t)
          (else (lp (cdr rest) (fx+ cnt 1)))))
    #t
    #f))

;; Fail-closed request payload bounds & bi-temporal interval firewall.
;; Returns `(values #t #f)` when admissible, or `(values #f reason-string)` when rejected.
(def (causal-ir-validate-request-bounds cir (user-prose : :string := ""))
  (cond
    ((not (hash-table? cir))
     (values #f "causal_ir payload must be a JSON object"))
    ((fx> (string-length user-prose) +cir-max-prose-chars+)
     (values #f "user prose exceeds causal_ir maximum length"))
    (else
     (let* ((eg (json-get cir "egress_cap"))
            (fs (json-get cir "facts"))
            (rs (json-get cir "retractions"))
            (drs (json-get cir "derivation_rules"))
            (dcs (json-get cir "diff_constraints"))
            (acts (json-get cir "actions"))
            (bws (json-get cir "belief_worlds"))
            (sf (json-get cir "safety_floor"))
            (lp (json-get cir "lifter_patch"))
            (lp-fs (and (hash-table? lp) (json-get lp "facts")))
            (fs-st (if (list? fs) (%cir-check-list-and-intervals fs +cir-max-facts+) 'ok))
            (rs-st (if (list? rs) (%cir-check-list-and-intervals rs +cir-max-retractions+) 'ok)))
       (cond
         ((and eg (or (not (real? eg)) (not (finite? eg)) (< eg 0.0)))
          (values #f "causal_ir egress_cap must be a finite non-negative number"))
         ((eq? fs-st 'overflow)
          (values #f "causal_ir facts exceed maximum bound"))
         ((eq? fs-st 'inverted)
          (values #f "causal_ir fact contains inverted bi-temporal interval (vt_start > vt_end)"))
         ((eq? rs-st 'overflow)
          (values #f "causal_ir retractions exceed maximum bound"))
         ((eq? rs-st 'inverted)
          (values #f "causal_ir retraction contains inverted bi-temporal interval (vt_start > vt_end)"))
         ((and (list? drs) (%cir-list-exceeds? drs +cir-max-rules+))
          (values #f "causal_ir derivation_rules exceed maximum bound"))
         ((and (list? dcs) (%cir-list-exceeds? dcs +cir-max-constraints+))
          (values #f "causal_ir diff_constraints exceed maximum bound"))
         ((and (list? acts) (%cir-list-exceeds? acts +cir-max-actions+))
          (values #f "causal_ir actions exceed maximum bound"))
         ((and (list? bws) (%cir-list-exceeds? bws +cir-max-belief-worlds+))
          (values #f "causal_ir belief_worlds exceed maximum bound"))
         ((and (list? sf) (%cir-list-exceeds? sf +cir-max-safety-floor+))
          (values #f "causal_ir safety_floor exceeds maximum bound"))
         ((and (list? lp-fs) (not (eq? (%cir-check-list-and-intervals lp-fs +cir-max-facts+) 'ok)))
          (values #f "causal_ir lifter_patch facts violate count or interval bounds"))
         (else
          (values #t #f)))))))

;; Apply validated declarative JSON Causal IR mutations directly into a live `causal-world`.
(def (cir-apply-world-mutations! (w : causal-world) cir)
  (let ((lifter-report #f)
        (distill-st #f)
        (lattice-steps 0)
        (res-spoofs 0))
    (let ((sf (json-get cir "safety_floor")))
      (when (list? sf)
        (for-each (lambda (s) (causal-world-add-safety-floor! w (cir-sym s))) sf)))
    (let ((fs (json-get cir "facts")))
      (when (list? fs)
        (for-each
          (lambda (f)
            (when (hash-table? f)
              (causal-world-assert-fact!
                w (cir-sym (json-get f "subject")) (cir-sym (json-get f "pred"))
                (cir-kleene-val (json-get f "val"))
                (cir-int (json-get f "vt_start") 0) (cir-int (json-get f "vt_end") 10000)
                (cir-sym (json-get f "authority") 'system-telemetry)
                (cir-sym (json-get f "provenance") 'http-causal-ir))))
          fs)))
    (let ((rs (json-get cir "retractions")))
      (when (list? rs)
        (for-each
          (lambda (r)
            (when (hash-table? r)
              (causal-world-retract-interval!
                w (cir-sym (json-get r "subject")) (cir-sym (json-get r "pred"))
                (cir-int (json-get r "vt_start") 0) (cir-int (json-get r "vt_end") 10000)
                (cir-sym (json-get r "authority") 'system-telemetry)
                'http-retraction)))
          rs)))
    (let ((res (json-get cir "resources"))
          (res-auth (cir-sym (json-get cir "resources_authority") 'system-telemetry)))
      (when (hash-table? res)
        (hash-for-each
          (lambda (k v)
            (when (and (real? v) (finite? v))
              (when (eq? (causal-world-set-resource! w (cir-sym k) v res-auth) 'authority-conflict-blocked)
                (set! res-spoofs (fx+ res-spoofs 1)))))
          res)))
    (let ((drs (json-get cir "derivation_rules")))
      (when (list? drs)
        (for-each
          (lambda (dr)
            (when (hash-table? dr)
              (let ((hd (cir-parse-fact-pair (json-get dr "head")))
                    (ps (let ((xs (json-get dr "premises")))
                          (if (list? xs) (filter pair? (map cir-parse-fact-pair xs)) '()))))
                (when hd
                  (causal-world-add-derivation-rule! w (cir-sym (json-get dr "id") 'rule) hd ps)))))
          drs)))
    (when (eq? (json-get cir "clear_diff_constraints") #t)
      (causal-world-clear-diff-constraints! w))
    (let ((lvs (json-get cir "lattice_vars")))
      (when (hash-table? lvs)
        (hash-for-each
          (lambda (k v)
            (when (and (list? v) (fx>= (length v) 2))
              (causal-world-set-lattice-var! w (cir-sym k) (cir-int (car v) 0) (cir-int (cadr v) 10))))
          lvs)))
    (let ((dcs (json-get cir "diff_constraints")))
      (when (list? dcs)
        (for-each
          (lambda (dc)
            (when (hash-table? dc)
              (causal-world-add-diff-constraint!
                w (cir-sym (json-get dc "lhs")) (cir-sym (json-get dc "rhs")) (cir-int (json-get dc "offset") 0))))
          dcs)
        (let-values (((_st steps) (causal-world-propagate-lattice! w 64)))
          (set! lattice-steps steps))))
    (let ((lp (json-get cir "lifter_patch")))
      (when (hash-table? lp)
        (let* ((cons-l (let ((c (json-get lp "constraints"))) (if (list? c) (map cir-sym c) '())))
               (facts-l (let ((fs (json-get lp "facts")))
                          (if (list? fs)
                            (filter list?
                              (map (lambda (f)
                                     (and (hash-table? f)
                                          (list (cir-sym (json-get f "subject"))
                                                (cir-sym (json-get f "pred"))
                                                (cir-kleene-val (json-get f "val"))
                                                (cir-int (json-get f "vt_start") 0)
                                                (cir-int (json-get f "vt_end") 10000))))
                                   fs))
                            '())))
               (assump-l (let ((as (json-get lp "assumptions")))
                           (if (list? as) (map (lambda (a) (if (list? a) (map cir-sym a) (cir-sym a))) as) '()))))
          (let ((lres (json-get lp "resources")))
            (when (hash-table? lres)
              (hash-for-each
                (lambda (k v)
                  (when (and (real? v) (finite? v))
                    (when (eq? (causal-world-set-resource! w (cir-sym k) v 'nl-lifter-hypothesis)
                               'authority-conflict-blocked)
                      (set! res-spoofs (fx+ res-spoofs 1)))))
                lres)))
          (set! lifter-report
            (causal-world-apply-lifter-patch!
              w (list (cons 'constraints cons-l)
                      (cons 'facts facts-l)
                      (cons 'assumptions assump-l)))))))
    (let ((dr (json-get cir "distill_rule")))
      (when (hash-table? dr)
        (let ((ps (let ((xs (json-get dr "premises"))) (if (list? xs) (map cir-parse-precond xs) '()))))
          (set! distill-st
            (causal-world-distill-rule!
              w (cir-sym (json-get dr "id") 'distilled)
              ps (cir-sym (json-get dr "recommend") 'no-op-safe-hold)
              (eq? (json-get dr "overrides_floor") #t)
              (eq? (json-get dr "contradicts_axioms") #t))))))
    (values lifter-report distill-st lattice-steps res-spoofs)))

(def (causal-ir-world-telemetry-hash (w : causal-world))
  (let ((t (causal-world-telemetry w))
        (h (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! h (symbol->string (car kv))
                   (if (symbol? (cdr kv)) (symbol->string (cdr kv)) (cdr kv))))
      t)
    h))
