;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Zero-Allocation Prefix Guards, CLI Usage Formatters, Protocol-Bridge
;;; Role-Bucket Validator & Cross-Island Isolation/Ordering Verifiers
;;; (`runtime/residency/serving-manifest-verify.ss`, `ADR-0152`, `REQ-JPROTO-43`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO
;;; `:clan/poo/mop` imports, and ZERO ASCII digits in the module path.
;;; Extracted from `runtime/residency/serving-manifest-index.ss` so every
;;; `serving-manifest-*.ss` module stays comfortably below 660 LOC (far under
;;; the 800 LOC structural ceiling) while `serving-manifest-proto.ss` keeps all
;;; compile-time `json-proto` manifest declarations and transparent re-exports.

(import (only-in :clan/poo/object .ref))

(export
  ;; Zero-Allocation Prefix & Substring Helpers (`ADR-0152`, `ADR-0155`)
  %has-prefix?
  %prefixes-overlap?
  %str-find-substr
  %str-contains?
  ;; Fail-Closed Protocol-Bridge Role-Bucket Validator
  validate-bridge-role-buckets!
  ;; CLI Usage Formatting
  %cli-canonical-entries
  %cli-canonical-flags
  %format-flag-token
  %wrap-flag-tokens
  %cli-format-usage
  ;; Verification & Reserved-Namespace Isolation Helpers
  %manifest-index-of
  %order-pair-ok?
  %verify-reserved-namespace-isolation
  %verify-manifest-disjoint-and-ordered)

;;; =========================================================================
;;; 1. Zero-Allocation Prefix Helpers (Pure `fx` Char Loop)
;;; =========================================================================

(def (%has-prefix? (pfx : :string) (s : :string))
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (let lp ((i 0))
           (cond
            ((fx>= i pn) #t)
            ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
            (else #f))))))

(def (%prefixes-overlap? (a : :string) (b : :string))
  (or (%has-prefix? a b)
      (%has-prefix? b a)))

(def (%str-find-substr (hay : :string) (needle : :string) (from : :fixnum := 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx< from 0) #f)
     ((fx= nn 0) (and (fx<= from hn) from))
     ((fx> (fx+ from nn) hn) #f)
     (else
      (let ((lim (fx- hn nn))
            (c0  (string-ref needle 0)))
        (let outer ((i from))
          (cond
           ((fx> i lim) #f)
           ((and (char=? (string-ref hay i) c0)
                 (let inner ((j 1))
                   (cond
                    ((fx>= j nn) #t)
                    ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                     (inner (fx+ j 1)))
                    (else #f))))
            i)
           (else (outer (fx+ i 1))))))))))

(def (%str-contains? (hay : :string) (needle : :string))
  (and (%str-find-substr hay needle 0) #t))

;;; =========================================================================
;;; 2. Fail-Closed Protocol-Bridge Role-Bucket Validator
;;; =========================================================================

;; Validates `bridge-role-buckets`: every entry is `(sym . pfx)` with unique
;; `sym != 'protocol`, non-empty `pfx`, and mutually prefix-free `pfx` across
;; all distinct buckets so classification is order-independent and pairwise
;; disjoint for arbitrary overlay bucket counts.
(def (validate-bridge-role-buckets! buckets)
  (unless (list? buckets)
    (error "bridge-role-buckets must be an alist" buckets))
  (let ((seen (make-hash-table)))
    (let lp-i ((xs buckets))
      (when (pair? xs)
        (let ((entry (car xs)))
          (unless (and (pair? entry)
                       (symbol? (car entry))
                       (string? (cdr entry))
                       (fx> (string-length (cdr entry)) 0))
            (error "bridge-role-buckets invalid entry (expected (symbol . non-empty-string))" entry))
          (let ((sym (car entry))
                (pfx (cdr entry)))
            (when (eq? sym 'protocol)
              (error "bridge-role-buckets cannot declare reserved default bucket" sym))
            (when (hash-get seen sym)
              (error "bridge-role-buckets duplicate bucket name" sym))
            (hash-put! seen sym pfx)
            (let lp-j ((ys (cdr xs)))
              (when (pair? ys)
                (let ((other (car ys)))
                  (when (and (pair? other) (string? (cdr other))
                             (%prefixes-overlap? pfx (cdr other)))
                    (error "bridge-role-buckets overlapping role prefixes"
                           (list sym pfx) other)))
                (lp-j (cdr ys))))))
        (lp-i (cdr xs)))))
  #t)

;;; =========================================================================
;;; 3. CLI Usage Formatting
;;; =========================================================================

(def (%cli-canonical-entries cli-proto)
  (let lp ((xs (.ref cli-proto 'flags)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs)
          (if (string=? (.ref (car xs) 'group) "canonical")
            (cons (car xs) acc)
            acc)))))

(def (%cli-canonical-flags cli-proto)
  (map (lambda (f) (.ref f 'flag)) (%cli-canonical-entries cli-proto)))

(def (%format-flag-token entry)
  (let ((fl (.ref entry 'flag))
        (ah (.ref entry 'arg-hint)))
    (if (fx= (string-length ah) 0)
      (string-append "[" fl "]")
      (string-append "[" fl " " ah "]"))))

(def (%wrap-flag-tokens prefix indent tokens per-line)
  (let ((out (open-output-string)))
    (display prefix out)
    (let lp ((xs tokens) (col 0))
      (when (pair? xs)
        (if (and (fx> col 0) (fx= (fxmodulo col per-line) 0))
          (begin (display "\n" out) (display indent out))
          (when (fx> col 0) (display " " out)))
        (display (car xs) out)
        (lp (cdr xs) (fx+ col 1))))
    (get-output-string out)))

(def (%cli-format-usage cli-proto)
  (let* ((sub  (.ref cli-proto 'subcommand))
         (pfx  (if (%has-prefix? "kontinuum " sub)
                 (string-append "  " sub " ")
                 (string-append "  kontinuum " sub " ")))
         (ind  (make-string (string-length pfx) #\space))
         (toks (append (map %format-flag-token (%cli-canonical-entries cli-proto))
                       (.ref cli-proto 'usage-tail))))
    (%wrap-flag-tokens pfx ind toks (.ref cli-proto 'usage-per-line))))

;;; =========================================================================
;;; 4. Disjointness, Ordering & Reserved-Namespace Isolation Verifiers
;;; =========================================================================

(def (%manifest-index-of manifest prefix)
  (let lp ((xs manifest) (i 0))
    (cond
     ((null? xs) #f)
     ((string=? (hash-get (car xs) "prefix") prefix) i)
     (else (lp (cdr xs) (fx+ i 1))))))

(def (%order-pair-ok? manifest pair)
  (let ((bi (%manifest-index-of manifest (car pair)))
        (ai (%manifest-index-of manifest (cdr pair))))
    (and bi ai (fx< bi ai))))

;; Verify cross-island reserved-namespace isolation (`ADR-0138`, `REQ-JPROTO-7`):
;;   1. No two distinct islands may declare overlapping `reserved-namespaces`.
;;   2. No concrete route in island A may overlap any reserved namespace owned
;;      by a distinct island B.
(def (%verify-reserved-namespace-isolation manifest reserved-pairs)
  (let ((viols '()))
    (let lp-i ((xs reserved-pairs))
      (when (pair? xs)
        (let ((is1 (caar xs)) (ns1 (cdar xs)))
          (let lp-j ((ys (cdr xs)))
            (when (pair? ys)
              (let ((is2 (caar ys)) (ns2 (cdar ys)))
                (when (and (not (string=? is1 is2))
                           (%prefixes-overlap? ns1 ns2))
                  (set! viols
                    (cons (hash ("kind" "namespace-namespace-overlap")
                                ("a_island" is1) ("a_namespace" ns1)
                                ("b_island" is2) ("b_namespace" ns2))
                          viols))))
              (lp-j (cdr ys)))))
        (lp-i (cdr xs))))
    (for-each
      (lambda (entry)
        (let ((ri (hash-get entry "island"))
              (rp (hash-get entry "prefix")))
          (for-each
            (lambda (np)
              (let ((ni (car np)) (ns (cdr np)))
                (when (and (not (string=? ri ni))
                           (%prefixes-overlap? rp ns))
                  (set! viols
                    (cons (hash ("kind" "route-foreign-namespace-overlap")
                                ("route_island" ri) ("route_prefix" rp)
                                ("owner_island" ni) ("reserved_namespace" ns))
                          viols)))))
            reserved-pairs)))
      manifest)
    (hash ("isolated" (null? viols))
          ("violation_count" (length viols))
          ("violations" (reverse viols))
          ("namespace_count" (length reserved-pairs)))))

(def (%verify-manifest-disjoint-and-ordered manifest constraints reserved)
  (let ((collisions '())
        (seen       (make-hash-table))
        (dups       0))
    (let lp-i ((xs manifest))
      (when (pair? xs)
        (let* ((e1  (car xs))
               (p1  (hash-get e1 "prefix"))
               (is1 (hash-get e1 "island")))
          (if (hash-get seen p1)
            (set! dups (fx+ dups 1))
            (hash-put! seen p1 is1))
          (let lp-j ((ys (cdr xs)))
            (when (pair? ys)
              (let* ((e2  (car ys))
                     (p2  (hash-get e2 "prefix"))
                     (is2 (hash-get e2 "island")))
                (when (and (not (string=? is1 is2))
                           (%prefixes-overlap? p1 p2))
                  (set! collisions
                    (cons (hash ("a_island" is1) ("a_prefix" p1)
                                ("b_island" is2) ("b_prefix" p2))
                          collisions))))
              (lp-j (cdr ys)))))
        (lp-i (cdr xs))))
    (let* ((ns-rep    (%verify-reserved-namespace-isolation manifest reserved))
           (async-ok? (%order-pair-ok? manifest '("/v1/microkernel/async/" . "/v1/microkernel/")))
           (hz-ok?    (%order-pair-ok? manifest '("/healthz" . "/health")))
           (resp-ok?  (%order-pair-ok? manifest '("/v1/responses/" . "/v1/responses")))
           (prot-ok?  (%order-pair-ok? manifest '("/v1/protocols/" . "/v1/protocols")))
           (all-ord?  (let lp ((cs constraints))
                        (cond
                         ((null? cs) #t)
                         ((%order-pair-ok? manifest (car cs)) (lp (cdr cs)))
                         (else #f)))))
      (hash ("disjoint" (null? collisions))
            ("collision_count" (length collisions))
            ("collisions" (reverse collisions))
            ("namespaces_isolated" (hash-get ns-rep "isolated"))
            ("namespace_violation_count" (hash-get ns-rep "violation_count"))
            ("namespace_violations" (hash-get ns-rep "violations"))
            ("reserved_namespace_count" (hash-get ns-rep "namespace_count"))
            ("duplicate_count" dups)
            ("async_before_micro" async-ok?)
            ("healthz_before_health" hz-ok?)
            ("responses_item_before_root" resp-ok?)
            ("protocols_item_before_root" prot-ok?)
            ("order_constraint_count" (length constraints))
            ("all_order_constraints_ok" all-ord?)
            ("island_count" 3)
            ("entry_count" (length manifest))))))
