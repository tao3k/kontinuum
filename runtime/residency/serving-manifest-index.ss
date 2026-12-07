;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Index Compilers, Generic Protocol-Bridge Role-Bucket Classifier,
;;; Strict Single-Segment Path Guards, CLI Formatters & Isolation Verifiers
;;; (`runtime/residency/serving-manifest-index.ss`, `ADR-0149`, `REQ-JPROTO-36..37`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO
;;; `:clan/poo/mop` imports, and ZERO ASCII digits in the module path.
;;; Extracted from `runtime/residency/serving-manifest-proto.ss` so every
;;; module under `runtime/residency/` stays strictly under 800 LOC while
;;; `serving-manifest-proto.ss` keeps all `(json-proto ...)` manifest calls
;;; and transparently re-exports every historical symbol.

(import (only-in :clan/poo/object .call .ref))

(export
  ;; String & Path Helpers
  %has-prefix?
  %prefixes-overlap?
  proto-strip-query
  proto-prefix-item-match?
  %seal->sym
  %role->sym
  %mp-key
  ;; Prototype Inheritance Flattening
  island-effective-routes
  island-effective-sub-routes
  island-effective-order-constraints
  island-effective-reserved-namespaces
  %build-reserved-namespace-pairs
  %route-entry->manifest-hash
  %build-manifest-list
  %build-order-constraints
  ;; Island-2 & Island-3 Index Compilers
  %compile-island-two-index
  %island-routes-by-adr
  %island-two-lookup
  %compile-island-three-index
  +i3-managed-prefixes+
  %island-three-managed-path?
  %island-three-lookup
  %island-three-deprecated?
  %island-three-successor
  ;; CLI Usage Formatting
  %cli-canonical-entries
  %cli-canonical-flags
  %format-flag-token
  %wrap-flag-tokens
  %cli-format-usage
  ;; Generic Surface Index Compiler
  %match-prefix-items
  %surface-routes
  %surface-order-pairs
  %surface-order-ok?
  %compile-surface-index
  %surface-index-lookup
  %surface-index-summary
  ;; Generic POO-Slot-Driven Protocol-Bridge Role-Bucket Compiler (REQ-JPROTO-36)
  +default-bridge-role-buckets+
  validate-bridge-role-buckets!
  %classify-bridge-role
  %bridge-ordered-routes
  %compile-bridge-index
  %bridge-primary-route?
  %bridge-classify-path
  %bridge-role-path?
  %bridge-index-lookup
  %bridge-index-summary
  ;; Verification & Reserved-Namespace Isolation Helpers
  %manifest-index-of
  %order-pair-ok?
  %verify-reserved-namespace-isolation
  %verify-manifest-disjoint-and-ordered)

;;; =========================================================================
;;; 1. String & Path Helpers
;;; =========================================================================

(def (%has-prefix? (pfx : :string) (s : :string))
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (string=? (substring s 0 pn) pfx))))

(def (%prefixes-overlap? (a : :string) (b : :string))
  (or (%has-prefix? a b)
      (%has-prefix? b a)))

(def (proto-strip-query (raw : :string))
  (let ((n (string-length raw)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) raw)
       ((char=? (string-ref raw i) #\?) (substring raw 0 i))
       (else (lp (fx+ i 1)))))))

;; Strict single-segment item match for `prefix-item` routes (`ADR-0147`, Audit `F24`):
;; rejects empty `{id}`, exact dot-segments `.` and `..`, embedded `/`, `\`, `%`,
;; `#`, `?`, whitespace/control (`<= 0x20`), and DEL (`0x7f`) across all islands
;; and `cluster-router-epp` while allowing versioned dots like `v1.0`.
(def (proto-prefix-item-match? (pfx : :string) (path : :string))
  (let ((pn (string-length pfx))
        (sn (string-length path)))
    (and (fx> sn pn)
         (string=? (substring path 0 pn) pfx)
         (let ((seg-len (fx- sn pn)))
           (and (not (and (fx= seg-len 1) (char=? (string-ref path pn) #\.)))
                (not (and (fx= seg-len 2)
                          (char=? (string-ref path pn) #\.)
                          (char=? (string-ref path (fx+ pn 1)) #\.)))
                (let lp ((i pn))
                  (if (fx>= i sn)
                    #t
                    (let* ((c  (string-ref path i))
                           (ci (char->integer c)))
                      (if (or (fx<= ci 32) (fx= ci 127)
                              (char=? c #\/) (char=? c #\\)
                              (char=? c #\%) (char=? c #\#) (char=? c #\?))
                        #f
                        (lp (fx+ i 1)))))))))))

(def (%seal->sym (s : :string))
  (cond
   ((string=? s "required-u32")    'required-u32)
   ((string=? s "optional-u32")    'optional-u32)
   ((string=? s "operator-reaper") 'operator-reaper)
   ((string=? s "admin-bearer")    'admin-bearer)
   (else                           'none)))

(def (%role->sym (s : :string))
  (string->symbol s))

(def (%mp-key (method : :string) (path : :string))
  (string-append method " " path))

;;; =========================================================================
;;; 2. Prototype Inheritance Flattening
;;; =========================================================================

(def (island-effective-routes proto)
  (append (.ref proto 'routes) (.ref proto 'extra-routes)))

(def (island-effective-sub-routes proto)
  (append (.ref proto 'sub-routes) (.ref proto 'extra-sub-routes)))

(def (island-effective-order-constraints proto)
  (append (.ref proto 'order-constraints) (.ref proto 'extra-order-constraints)))

(def (island-effective-reserved-namespaces proto)
  (append (.ref proto 'reserved-namespaces) (.ref proto 'extra-reserved-namespaces)))

(def (%build-reserved-namespace-pairs islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl  (car xs))
             (name (.ref isl 'island-name)))
        (lp (cdr xs)
            (let nlp ((ns (island-effective-reserved-namespaces isl)) (a acc))
              (if (null? ns)
                a
                (nlp (cdr ns) (cons (cons name (car ns)) a)))))))))

(def (%route-entry->manifest-hash (island-name : :string) entry)
  (hash ("island" island-name)
        ("prefix" (.ref entry 'path))
        ("match"  (.ref entry 'match))
        ("adr"    (.ref entry 'adr))))

(def (%build-manifest-list islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl  (car xs))
             (name (.ref isl 'island-name)))
        (lp (cdr xs)
            (let rlp ((rs (island-effective-routes isl)) (a acc))
              (if (null? rs)
                a
                (rlp (cdr rs) (cons (%route-entry->manifest-hash name (car rs)) a)))))))))

(def (%build-order-constraints islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl (car xs))
             (cs  (island-effective-order-constraints isl)))
        (lp (cdr xs)
            (let clp ((ys cs) (a acc))
              (if (null? ys)
                a
                (clp (cdr ys)
                     (cons (cons (.ref (car ys) 'before) (.ref (car ys) 'after)) a)))))))))

;;; =========================================================================
;;; 3. Island-2 & Island-3 Lazy Index Compilers
;;; =========================================================================

(def (%compile-island-two-index proto)
  (let ((tenant-posts '()) (reaper-posts '()) (gets '())
        (sse-posts '()) (query-gets '()) (exact-tbl (make-hash-table)))
    (for-each
      (lambda (e)
        (let ((p (.ref e 'path)) (m (.ref e 'match)) (meths (.ref e 'methods))
              (seal (.ref e 'tenant-seal)) (sse? (.ref e 'sse)))
          (when (member "POST" meths)
            (let* ((tag  (if (string=? seal "operator-reaper") 'reaper-post 'tenant-post))
                   (add! (lambda (rp)
                           (hash-put! exact-tbl (%mp-key "POST" rp) tag)
                           (if (eq? tag 'reaper-post)
                             (set! reaper-posts (cons rp reaper-posts))
                             (set! tenant-posts (cons rp tenant-posts))))))
              (add! p)
              (cond
               ((string=? m "exact+stream")
                (let ((sp (string-append p "/stream")))
                  (add! sp)
                  (when sse? (set! sse-posts (cons sp sse-posts)))))
               (sse? (set! sse-posts (cons p sse-posts))))))
          (when (member "GET" meths)
            (set! gets (cons p gets))
            (if (string=? m "exact+query")
              (begin
                (hash-put! exact-tbl (%mp-key "GET" p) 'get-query)
                (set! query-gets (cons (string-append p "?") query-gets)))
              (hash-put! exact-tbl (%mp-key "GET" p) 'get-exact)))))
      (island-effective-routes proto))
    (vector (reverse tenant-posts) (reverse reaper-posts) (reverse gets)
            (reverse sse-posts) (reverse query-gets) exact-tbl)))

(def (%island-routes-by-adr proto (adr : :string))
  (let lp ((xs (island-effective-routes proto)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs)
          (if (string=? (.ref (car xs) 'adr) adr)
            (cons (.ref (car xs) 'path) acc)
            acc)))))

(def (%island-two-lookup idx method path)
  (and (string? method) (string? path)
       (or (hash-get (vector-ref idx 5) (%mp-key method path))
           (and (string=? method "GET")
                (let lp ((ps (vector-ref idx 4)))
                  (cond ((null? ps) #f)
                        ((%has-prefix? (car ps) path) 'get-query)
                        (else (lp (cdr ps)))))))))

(def (%compile-island-three-index proto)
  (let ((emmu-exact '()) (pack-adm-post '()) (prefix-get '()) (probe-get '())
        (pack-tenant-post '()) (operator-post '()) (admin-leg-post '()) (admin-leg-get '())
        (std-post '()) (std-get '()) (std-delete '()) (opt-u32-post '()) (req-u32-post '())
        (exact-seal-tbl (make-hash-table)) (exact-role-tbl (make-hash-table))
        (item-entries '()) (managed-exact (make-hash-table)) (dep-tbl (make-hash-table)))
    (def (record-meta! e)
      (when (.ref e 'deprecated)
        (hash-put! dep-tbl (.ref e 'path) (.ref e 'successor))))
    (def (record-dispatch! e)
      (let ((p (.ref e 'path)) (m (.ref e 'match)) (meths (.ref e 'methods))
            (seal (%seal->sym (.ref e 'tenant-seal))) (role (%role->sym (.ref e 'role))))
        (record-meta! e)
        (cond
         ((string=? m "exact")
          (hash-put! managed-exact p #t)
          (for-each
            (lambda (meth)
              (let ((k (%mp-key meth p)))
                (hash-put! exact-seal-tbl k seal)
                (hash-put! exact-role-tbl k role)))
            meths)
          (when (member "POST" meths)
            (cond ((eq? seal 'required-u32) (set! req-u32-post (cons p req-u32-post)))
                  ((eq? seal 'optional-u32) (set! opt-u32-post (cons p opt-u32-post))))))
         ((string=? m "prefix-item")
          (set! item-entries (cons (vector p meths seal role) item-entries))))))
    (for-each
      (lambda (e)
        (record-meta! e)
        (unless (string=? (.ref e 'match) "prefix")
          (record-dispatch! e)
          (when (string=? (.ref e 'role) "probe-get")
            (set! probe-get (cons (.ref e 'path) probe-get)))))
      (.ref proto 'routes))
    (for-each
      (lambda (e)
        (record-dispatch! e)
        (let ((p (.ref e 'path)) (r (.ref e 'role)) (ms (.ref e 'methods)))
          (when (member "POST" ms)
            (cond
             ((string=? r "tenant-emmu-post")      (set! emmu-exact (cons p emmu-exact)))
             ((string=? r "tenant-packstore-post") (set! pack-adm-post (cons p pack-adm-post)) (set! pack-tenant-post (cons p pack-tenant-post)))
             ((string=? r "operator-post")         (set! pack-adm-post (cons p pack-adm-post)) (set! operator-post (cons p operator-post)))
             ((string=? r "admin-bearer-post")     (set! pack-adm-post (cons p pack-adm-post)) (set! admin-leg-post (cons p admin-leg-post)))))
          (when (member "GET" ms)
            (set! prefix-get (cons p prefix-get))
            (when (string=? r "admin-bearer-get") (set! admin-leg-get (cons p admin-leg-get))))))
      (island-effective-sub-routes proto))
    (for-each
      (lambda (e)
        (record-dispatch! e)
        (let ((p (.ref e 'path)) (ms (.ref e 'methods)))
          (when (member "POST" ms)   (set! std-post   (cons p std-post)))
          (when (member "GET" ms)    (set! std-get    (cons p std-get)))
          (when (member "DELETE" ms) (set! std-delete (cons p std-delete)))))
      (.ref proto 'extra-routes))
    (let* ((em (reverse emmu-exact)) (pa (reverse pack-adm-post))
           (pg (reverse prefix-get)) (pr (reverse probe-get))
           (sp (reverse std-post))   (sg (reverse std-get)) (sd (reverse std-delete))
           (pp (append em pa)))
      (vector em pa pg pr (reverse pack-tenant-post) (reverse operator-post)
              (reverse admin-leg-post) (reverse admin-leg-get) sp sg sd
              (reverse opt-u32-post) (reverse req-u32-post)
              exact-seal-tbl exact-role-tbl (reverse item-entries) managed-exact dep-tbl
              pp (+ (length pp) 1 (length sp)) (+ (length pg) (length pr) (length sg)) (length sd)))))

(def +i3-managed-prefixes+
  '("/v1/8d/" "/v1/mesh/" "/admin/" "/v1/responses/" "/v1/protocols/" "/v1/routing/"))

(def (%island-three-managed-path? idx path)
  (and (string? path)
       (let ((clean (proto-strip-query path)))
         (or (and (hash-get (vector-ref idx 16) clean) #t)
             (let lp ((ps +i3-managed-prefixes+))
               (and (pair? ps) (or (%has-prefix? (car ps) clean) (lp (cdr ps)))))))))

(def (%island-three-lookup idx method raw-path tbl-slot val-slot default)
  (if (and (string? method) (string? raw-path))
    (let ((clean (proto-strip-query raw-path)))
      (or (hash-get (vector-ref idx tbl-slot) (%mp-key method clean))
          (%match-prefix-items (vector-ref idx 15) method clean val-slot)
          default))
    default))

(def (%island-three-deprecated? idx raw-path)
  (and (string? raw-path)
       (let ((clean (proto-strip-query raw-path)))
         (or (and (hash-get (vector-ref idx 17) clean) #t)
             (%has-prefix? "/v1/8d/" clean)))))

(def (%island-three-successor idx raw-path)
  (if (not (string? raw-path))
    ""
    (let ((clean (proto-strip-query raw-path)))
      (or (hash-get (vector-ref idx 17) clean)
          (if (%has-prefix? "/v1/8d/" clean) "/v1/responses" "")))))

;;; =========================================================================
;;; 4. CLI Usage Formatting & Generic Surface Index Compiler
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

;; Shared strict single-segment `prefix-item` matcher for all surfaces.
(def (%match-prefix-items items method clean (val-slot 2))
  (let lp ((xs items))
    (cond
     ((null? xs) #f)
     ((and (proto-prefix-item-match? (vector-ref (car xs) 0) clean)
           (or (not method) (member method (vector-ref (car xs) 1))))
      (vector-ref (car xs) val-slot))
     (else (lp (cdr xs))))))

(def (%surface-routes proto)
  (let ((nm (.ref proto 'island-name)))
    (map (lambda (e) (%route-entry->manifest-hash nm e))
         (.call proto .effective-routes))))

(def (%surface-order-pairs proto)
  (map (lambda (c) (cons (.ref c 'before) (.ref c 'after)))
       (island-effective-order-constraints proto)))

(def (%surface-order-ok? proto)
  (let ((rts (%surface-routes proto)))
    (let lp ((xs (%surface-order-pairs proto)))
      (cond
       ((null? xs) #t)
       ((%order-pair-ok? rts (car xs)) (lp (cdr xs)))
       (else #f)))))

(def (%compile-surface-index proto)
  (let ((tbl (make-hash-table)) (items '()) (pc 0) (gc 0) (dc 0))
    (for-each
      (lambda (e)
        (let ((p (.ref e 'path)) (m (.ref e 'match))
              (meths (.ref e 'methods)) (seal (%seal->sym (.ref e 'tenant-seal))))
          (for-each
            (lambda (meth)
              (cond
               ((string=? meth "POST")   (set! pc (fx+ pc 1)))
               ((string=? meth "GET")    (set! gc (fx+ gc 1)))
               ((string=? meth "DELETE") (set! dc (fx+ dc 1)))))
            meths)
          (if (string=? m "prefix-item")
            (set! items (cons (vector p meths seal) items))
            (for-each (lambda (meth) (hash-put! tbl (%mp-key meth p) seal)) meths))))
      (island-effective-routes proto))
    (vector tbl (reverse items) pc gc dc)))

(def (%surface-index-lookup idx method raw-path)
  (and (string? method) (string? raw-path)
       (let* ((clean (proto-strip-query raw-path))
              (hit   (hash-get (vector-ref idx 0) (%mp-key method clean))))
         (or hit (%match-prefix-items (vector-ref idx 1) method clean)))))

(def (%surface-index-summary proto)
  (let* ((idx (:- (.ref proto 'compiled-surface) :vector))
         (pc  (vector-ref idx 2))
         (gc  (vector-ref idx 3))
         (dc  (vector-ref idx 4))
         (rts (%surface-routes proto))
         (out (hash ("manifest_entries" (length rts))
                    ("post_count" pc)
                    ("get_count" gc)
                    ("total_live_routes" (+ pc gc dc)))))
    (when (.ref proto 'summary-include-delete?)
      (hash-put! out "delete_count" dc))
    (when (.ref proto 'summary-include-orders?)
      (let ((cs (%surface-order-pairs proto)))
        (hash-put! out "order_constraint_count" (length cs))
        (hash-put! out "order_constraints_ok" (%surface-order-ok? proto))))
    out))

;;; =========================================================================
;;; 5. Generic POO-Slot-Driven Protocol-Bridge Role-Bucket Compiler (ADR-0149)
;;; =========================================================================

(def +default-bridge-role-buckets+
  '((handoff   . "bridge-primary-handoff-")
    (quorum    . "bridge-primary-quorum-")
    (reconcile . "bridge-primary-reconcile-")))

;; Fail-closed validation of `bridge-role-buckets`: every entry is `(sym . pfx)`
;; with unique `sym != 'protocol`, non-empty `pfx`, and mutually prefix-free
;; `pfx` across all distinct buckets so classification is order-independent and
;; pairwise disjoint for arbitrary overlay bucket counts.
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

(def (%classify-bridge-role buckets (role : :string))
  (let lp ((xs buckets))
    (cond
     ((null? xs) 'protocol)
     ((%has-prefix? (cdar xs) role) (caar xs))
     (else (lp (cdr xs))))))

;; Partition protocol-bridge routes so primary overlays always precede fallback entries.
(def (%bridge-ordered-routes proto)
  (let lp ((xs (island-effective-routes proto)) (prim '()) (fall '()))
    (if (null? xs)
      (append (reverse prim) (reverse fall))
      (let ((e (car xs)))
        (if (%has-prefix? "bridge-primary-" (.ref e 'role))
          (lp (cdr xs) (cons e prim) fall)
          (lp (cdr xs) prim (cons e fall)))))))

;; Generic N-bucket single-table protocol-bridge compiler (`ADR-0149`, `REQ-JPROTO-36`).
;; Adding a new `/v1/protocols/<subfeature>/*` overlay extends `bridge-role-buckets`
;; on the POO prototype without modifying this compiler.
;; Layout: `#(ptbl ftbl items class-tbl counts-tbl pric falc pc gc)` (9 slots).
(def (%compile-bridge-index proto)
  (let ((buckets    (.ref proto 'bridge-role-buckets))
        (ptbl       (make-hash-table))
        (ftbl       (make-hash-table))
        (class-tbl  (make-hash-table))
        (counts-tbl (make-hash-table))
        (items      '())
        (pric 0) (falc 0) (pc 0) (gc 0))
    (validate-bridge-role-buckets! buckets)
    (for-each (lambda (bp) (hash-put! counts-tbl (car bp) 0)) buckets)
    (for-each
      (lambda (e)
        (let* ((p      (.ref e 'path))
               (m      (.ref e 'match))
               (meths  (.ref e 'methods))
               (role   (.ref e 'role))
               (prim?  (%has-prefix? "bridge-primary-" role))
               (bucket (%classify-bridge-role buckets role))
               (seal   (%seal->sym (.ref e 'tenant-seal))))
          (unless (string=? m "prefix-item")
            (let ((prev (hash-get class-tbl p)))
              (when (and prev (not (eq? prev bucket)))
                (error "bridge role-bucket path conflict across distinct buckets"
                       p prev bucket))
              (hash-put! class-tbl p bucket)))
          (for-each
            (lambda (meth)
              (if prim? (set! pric (fx+ pric 1)) (set! falc (fx+ falc 1)))
              (unless (eq? bucket 'protocol)
                (hash-put! counts-tbl bucket (fx+ (hash-get counts-tbl bucket) 1)))
              (cond ((string=? meth "POST") (set! pc (fx+ pc 1)))
                    ((string=? meth "GET")  (set! gc (fx+ gc 1)))))
            meths)
          (cond
           (prim? (for-each (lambda (meth) (hash-put! ptbl (%mp-key meth p) seal)) meths))
           ((string=? m "prefix-item") (set! items (cons (vector p meths seal bucket) items)))
           (else  (for-each (lambda (meth) (hash-put! ftbl (%mp-key meth p) seal)) meths)))))
      (%bridge-ordered-routes proto))
    (vector ptbl ftbl (reverse items) class-tbl counts-tbl pric falc pc gc)))

(def (%bridge-primary-route? idx method raw-path)
  (and (string? method) (string? raw-path)
       (and (hash-get (vector-ref idx 0) (%mp-key method (proto-strip-query raw-path))) #t)))

;; Single O(1) probe returning the unique bucket symbol (e.g. `'handoff`,
;; `'quorum`, `'reconcile`, any child overlay bucket, or `'protocol`), or `#f`.
(def (%bridge-classify-path idx raw-path)
  (and (string? raw-path)
       (let ((clean (proto-strip-query raw-path)))
         (or (hash-get (vector-ref idx 3) clean)
             (%match-prefix-items (vector-ref idx 2) #f clean 3)))))

(def (%bridge-role-path? idx bucket raw-path)
  (and (symbol? bucket)
       (eq? (%bridge-classify-path idx raw-path) bucket)))

(def (%bridge-index-lookup idx method raw-path idwr-present?)
  (and (string? method) (string? raw-path)
       (let* ((clean (proto-strip-query raw-path))
              (k     (%mp-key method clean))
              (phit  (hash-get (vector-ref idx 0) k)))
         (cond
          (phit phit)
          (idwr-present? #f)
          ((hash-get (vector-ref idx 1) k) => values)
          (else (%match-prefix-items (vector-ref idx 2) method clean))))))

(def (%bridge-index-summary proto)
  (let* ((idx     (:- (.ref proto 'compiled-bridge) :vector))
         (buckets (.ref proto 'bridge-role-buckets))
         (ctbl    (vector-ref idx 4))
         (pc      (vector-ref idx 7))
         (gc      (vector-ref idx 8))
         (cs      (%surface-order-pairs proto))
         (bcounts (make-hash-table))
         (out     (hash ("manifest_entries" (length (%surface-routes proto)))
                        ("primary_count" (vector-ref idx 5))
                        ("fallback_count" (vector-ref idx 6))
                        ("post_count" pc)
                        ("get_count" gc)
                        ("total_live_routes" (+ pc gc))
                        ("order_constraint_count" (length cs))
                        ("order_constraints_ok" (%surface-order-ok? proto))
                        ("role_buckets" (map (lambda (bp) (symbol->string (car bp))) buckets))
                        ("bucket_counts" bcounts))))
    (for-each
      (lambda (bp)
        (let* ((bsym (car bp))
               (bstr (symbol->string bsym))
               (cnt  (or (hash-get ctbl bsym) 0)))
          (hash-put! out (string-append bstr "_count") cnt)
          (hash-put! bcounts bstr cnt)))
      buckets)
    out))

;;; =========================================================================
;;; 6. Disjointness, Ordering & Reserved-Namespace Isolation Verifiers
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
