;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Zero-Allocation Index Compilers, Generic Protocol-Bridge Role-Bucket
;;; Classifier & Strict Single-Segment Path Guards
;;; (`runtime/residency/serving-manifest-index.ss`, `ADR-0149`, `ADR-0152`,
;;; `REQ-JPROTO-36..37`, `REQ-JPROTO-42..43`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO
;;; `:clan/poo/mop` imports, and ZERO ASCII digits in the module path.
;;; CLI usage formatters, bucket validation, and cross-island isolation
;;; verifiers live in `./serving-manifest-verify.ss` so every
;;; `serving-manifest-*.ss` module stays comfortably below 660 LOC (`< 800L`).
;;; All exact route tables store two-level `path -> ((method . val) ...)`
;;; buckets via `%mp-put!` / `%mp-get` to eliminate per-request `string-append`
;;; heap allocations across every HTTP lookup.

(import (only-in :clan/poo/object .call .ref)
        :tao3k/kontinuum/runtime/residency/serving-manifest-verify)

(export
  ;; Zero-Allocation Path & Two-Level Method/Path Helpers
  proto-strip-query
  proto-prefix-item-match?
  %seal->sym
  %role->sym
  %mp-put!
  %mp-get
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
  ;; Generic Surface Index Compiler
  %match-prefix-items
  %surface-routes
  %surface-order-pairs
  %surface-order-ok?
  %compile-surface-index
  %surface-index-lookup
  %surface-index-summary
  ;; Generic POO-Slot-Driven Protocol-Bridge Role-Bucket Compiler
  +default-bridge-role-buckets+
  %classify-bridge-role
  %bridge-ordered-routes
  %bridge-routes-for-buckets
  %compile-bridge-index
  %bridge-primary-route?
  %bridge-classify-path
  %bridge-role-path?
  %bridge-index-lookup
  %bridge-index-summary)

;;; =========================================================================
;;; 1. Zero-Allocation Path & Two-Level Method/Path Index Helpers
;;; =========================================================================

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
;; Zero heap allocation (`%has-prefix?` uses pure `fx` char comparison).
(def (proto-prefix-item-match? (pfx : :string) (path : :string))
  (let ((pn (string-length pfx))
        (sn (string-length path)))
    (and (fx> sn pn)
         (%has-prefix? pfx path)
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

;; Two-level exact route table: `path -> ((method . val) ...)`.
;; Each path hosts at most 1-3 HTTP methods, so `%mp-get` performs ONE O(1)
;; hash probe on `path` with zero `string-append` heap allocation per request.
(def (%mp-put! tbl (method : :string) (path : :string) val)
  (let ((cur (hash-get tbl path)))
    (hash-put! tbl path
      (if (not cur)
        (list (cons method val))
        (let lp ((xs cur) (acc '()))
          (cond
           ((null? xs) (reverse (cons (cons method val) acc)))
           ((string=? (caar xs) method)
            (append (reverse acc) (cons (cons method val) (cdr xs))))
           (else (lp (cdr xs) (cons (car xs) acc)))))))))

(def (%mp-get tbl (method : :string) (path : :string))
  (let ((entries (hash-get tbl path)))
    (and entries
         (let lp ((xs entries))
           (cond
            ((null? xs) #f)
            ((string=? (caar xs) method) (cdar xs))
            (else (lp (cdr xs))))))))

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
                           (%mp-put! exact-tbl "POST" rp tag)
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
                (%mp-put! exact-tbl "GET" p 'get-query)
                (set! query-gets (cons (string-append p "?") query-gets)))
              (%mp-put! exact-tbl "GET" p 'get-exact)))))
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
       (or (%mp-get (vector-ref idx 5) method path)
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
              (%mp-put! exact-seal-tbl meth p seal)
              (%mp-put! exact-role-tbl meth p role))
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
      (or (%mp-get (vector-ref idx tbl-slot) method clean)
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
;;; 4. Generic Surface Index Compiler
;;; =========================================================================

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
            (for-each (lambda (meth) (%mp-put! tbl meth p seal)) meths))))
      (island-effective-routes proto))
    (vector tbl (reverse items) pc gc dc)))

(def (%surface-index-lookup idx method raw-path)
  (and (string? method) (string? raw-path)
       (let* ((clean (proto-strip-query raw-path))
              (hit   (%mp-get (vector-ref idx 0) method clean)))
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

;; Project ordered `(method path seal-sym bucket-sym adr)` tuples for a chosen
;; subset of bridge role-buckets directly from L1 `json-proto` (zero duplication).
(def (%bridge-routes-for-buckets proto target-buckets)
  (let ((buckets (.ref proto 'bridge-role-buckets))
        (acc '()))
    (for-each
      (lambda (e)
        (let ((b (%classify-bridge-role buckets (.ref e 'role))))
          (when (memq b target-buckets)
            (let ((p    (.ref e 'path))
                  (seal (%seal->sym (.ref e 'tenant-seal)))
                  (adr  (.ref e 'adr)))
              (for-each
                (lambda (meth)
                  (set! acc (cons (list meth p seal b adr) acc)))
                (.ref e 'methods))))))
      (%bridge-ordered-routes proto))
    (reverse acc)))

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
           (prim? (for-each (lambda (meth) (%mp-put! ptbl meth p seal)) meths))
           ((string=? m "prefix-item") (set! items (cons (vector p meths seal bucket) items)))
           (else  (for-each (lambda (meth) (%mp-put! ftbl meth p seal)) meths)))))
      (%bridge-ordered-routes proto))
    (vector ptbl ftbl (reverse items) class-tbl counts-tbl pric falc pc gc)))

(def (%bridge-primary-route? idx method raw-path)
  (and (string? method) (string? raw-path)
       (and (%mp-get (vector-ref idx 0) method (proto-strip-query raw-path)) #t)))

;; Single O(1) probe returning the unique bucket symbol (e.g. `'handoff`,
;; `'quorum`, `'reconcile`, `'topology`, any child overlay bucket, or `'protocol`), or `#f`.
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
              (phit  (%mp-get (vector-ref idx 0) method clean)))
         (cond
          (phit phit)
          (idwr-present? #f)
          ((%mp-get (vector-ref idx 1) method clean) => values)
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
