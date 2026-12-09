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
        :tao3k/kontinuum/server/http-plane/http-json)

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
     (cond ((string=? x "true") 'true)
           ((string=? x "false") 'false)
           ((string=? x "unknown") 'unknown)
           (else (string->symbol x))))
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
    ((and (list? x) (fx>= (length x) 2))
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
           (lbl   (or (and (string? (json-get h "label")) (json-get h "label")) (symbol->string id)))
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

(def (cir-str-find-ci (hay : :string) (needle : :string))
  (let* ((h (string-downcase hay))
         (n (string-downcase needle))
         (hlen (string-length h))
         (nlen (string-length n)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nlen) hlen) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nlen) #t)
                   ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                   (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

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
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- (char->integer (string-ref s i)) 48)) (fx+ digs 1))
            (if (fx> digs 0) acc #f)))))))

(def (cir-extract-user-prose obj)
  (let ((msgs (and (hash-table? obj) (json-get obj "messages")))
        (rawp (and (hash-table? obj) (json-get obj "prompt"))))
    (cond
      ((and (list? msgs) (pair? msgs))
       (let ((last-m (car (reverse msgs))))
         (or (and (hash-table? last-m) (string? (json-get last-m "content")) (json-get last-m "content"))
             "")))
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

(def (%intervals-monotonic? xs)
  (let lp ((rest xs))
    (cond
      ((null? rest) #t)
      ((hash-table? (car rest))
       (let ((vs (cir-int (json-get (car rest) "vt_start") 0))
             (ve (cir-int (json-get (car rest) "vt_end") 10000)))
         (and (<= vs ve) (lp (cdr rest)))))
      (else (lp (cdr rest))))))

;; Fail-closed request payload bounds & bi-temporal interval firewall.
;; Returns `(values #t #f)` when admissible, or `(values #f reason-string)` when rejected.
(def (causal-ir-validate-request-bounds cir (user-prose : :string := ""))
  (cond
    ((not (hash-table? cir))
     (values #f "causal_ir payload must be a JSON object"))
    ((fx> (string-length user-prose) +cir-max-prose-chars+)
     (values #f "user prose exceeds causal_ir maximum length"))
    (else
     (let ((eg (json-get cir "egress_cap"))
           (fs (json-get cir "facts"))
           (rs (json-get cir "retractions"))
           (drs (json-get cir "derivation_rules"))
           (dcs (json-get cir "diff_constraints"))
           (acts (json-get cir "actions"))
           (bws (json-get cir "belief_worlds"))
           (sf (json-get cir "safety_floor"))
           (lp (json-get cir "lifter_patch")))
       (cond
         ((and eg (or (not (real? eg)) (not (finite? eg)) (< eg 0.0)))
          (values #f "causal_ir egress_cap must be a finite non-negative number"))
         ((and (list? fs) (fx> (length fs) +cir-max-facts+))
          (values #f "causal_ir facts exceed maximum bound"))
         ((and (list? fs) (not (%intervals-monotonic? fs)))
          (values #f "causal_ir fact contains inverted bi-temporal interval (vt_start > vt_end)"))
         ((and (list? rs) (fx> (length rs) +cir-max-retractions+))
          (values #f "causal_ir retractions exceed maximum bound"))
         ((and (list? rs) (not (%intervals-monotonic? rs)))
          (values #f "causal_ir retraction contains inverted bi-temporal interval (vt_start > vt_end)"))
         ((and (list? drs) (fx> (length drs) +cir-max-rules+))
          (values #f "causal_ir derivation_rules exceed maximum bound"))
         ((and (list? dcs) (fx> (length dcs) +cir-max-constraints+))
          (values #f "causal_ir diff_constraints exceed maximum bound"))
         ((and (list? acts) (fx> (length acts) +cir-max-actions+))
          (values #f "causal_ir actions exceed maximum bound"))
         ((and (list? bws) (fx> (length bws) +cir-max-belief-worlds+))
          (values #f "causal_ir belief_worlds exceed maximum bound"))
         ((and (list? sf) (fx> (length sf) +cir-max-safety-floor+))
          (values #f "causal_ir safety_floor exceeds maximum bound"))
         ((and (hash-table? lp) (list? (json-get lp "facts"))
               (or (fx> (length (json-get lp "facts")) +cir-max-facts+)
                   (not (%intervals-monotonic? (json-get lp "facts")))))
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
              ps (cir-sym (json-get dr "recommend") 'read-only-circuit-breaker)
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
