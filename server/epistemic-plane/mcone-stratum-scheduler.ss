;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/mcone-stratum-scheduler
;;; Feature:   Structural-DAG Topological Hole-Stratum Certifier,
;;;            Policy Firewall, Hardware Hole-Width Partitioner, and
;;;            Canonical Inter-Stratum Recurrent/KV Reconcile Barrier.
;;;
;;; Guarantees:
;;;   1. Pairwise DAG independence inside every parallel stratum:
;;;      for all distinct u, v in stratum k, neither Reach(u, v) nor Reach(v, u).
;;;   2. Strict topological ordering across strata:
;;;      for every dependency edge u -> v, stratum(u) < stratum(v).
;;;   3. Explicit policy firewall: default execution mode is strict sequential
;;;      zero-ULP (spec-parallelizable? = #f); parallel multi-hole strata run
;;;      only under explicit opt-in policy.
;;;   4. Hardware hole-width caps: at most 8 concurrent holes for recurrent GDN
;;;      zero-blit waves and at most 16 concurrent holes for pure-attention CB.
;;;   5. Mandatory canonical-order recurrent/KV reconcile barrier between any
;;;      non-terminal parallel stratum and the next stratum; terminal strata
;;;      require zero reconcile passes.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/telemetry/objects
        "serving-regime-mop.ss"
        "mcone-hole-mop.ss")

(export
  ;; Hardware concurrency caps
  +mcone-gdn-zero-blit-cap+
  +mcone-pure-attn-cap+

  ;; Typed structs
  (struct-out mcone-dep-edge)
  (struct-out mcone-execution-policy)
  (struct-out mcone-stratum-layer)
  (struct-out mcone-stratum-certificate)
  (struct-out mcone-stratum-plan)
  (struct-out mcone-stratum-exec-state)

  ;; Policy constructors
  make-strict-sequential-policy
  make-spec-parallelizable-policy
  mcone-policy-effective-cap

  ;; Dependency derivation & stratified template parser
  derive-cone-dependency-edges
  parse-stratified-hole-template

  ;; Reachability, certification & topological stratum compiler
  compute-dag-reachability
  dag-reachable?
  certify-mcone-stratum-independence
  compile-mcone-stratum-plan

  ;; Runtime execution barrier & conservation law
  create-mcone-stratum-exec-state
  mcone-stratum-admit-parallel-launch?
  mcone-stratum-begin-layer!
  mcone-stratum-complete-layer!
  mcone-stratum-record-reconcile!
  mcone-stratum-beats-sequential?

  ;; Declarative POO scheduler & 128B still telemetry
  StructuralDagMconeScheduler.
  default-mcone-stratum-telemetry-sink
  MconeStratumTelemetryCollector.
  mcone-stratum-telemetry-snapshot
  reset-mcone-stratum-telemetry!)

;; ============================================================================
;; 1. Constants & 128B `still` Telemetry Sink
;; ============================================================================

(def +mcone-gdn-zero-blit-cap+ 8)
(def +mcone-pure-attn-cap+     16)

;; Telemetry slots:
;;   0=plans-compiled      1=plans-rejected-cyclic  2=parallel-strata-admitted
;;   3=dep-launch-rejected 4=unreconciled-rejected  5=seq-policy-enforced
;;   6=reconciles-done     7=terminal-zero-reconcile
(def default-mcone-stratum-telemetry-sink
  (make-still-telemetry-sink
    16
    '(mcone-stratum-plans-compiled
      mcone-stratum-plans-rejected-cyclic
      mcone-stratum-parallel-admitted
      mcone-stratum-dep-launch-rejected
      mcone-stratum-unreconciled-rejected
      mcone-stratum-seq-policy-enforced
      mcone-stratum-reconciles-done
      mcone-stratum-terminal-zero-reconcile)))

(.def (MconeStratumTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'mcone-stratum-scheduler-telemetry
  implementation-name: 'still-slab-backed-mcone-stratum-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-mcone-stratum-telemetry-sink)

(def (reset-mcone-stratum-telemetry!) => :void
  (telemetry-sink-reset! default-mcone-stratum-telemetry-sink)
  (void))

(def (mcone-stratum-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-mcone-stratum-telemetry-sink idx)))
                s))))
    (list (cons 'plans-compiled          (rd 0))
          (cons 'plans-rejected-cyclic   (rd 1))
          (cons 'parallel-strata-admitted (rd 2))
          (cons 'dep-launch-rejected     (rd 3))
          (cons 'unreconciled-rejected   (rd 4))
          (cons 'seq-policy-enforced     (rd 5))
          (cons 'reconciles-done         (rd 6))
          (cons 'terminal-zero-reconcile (rd 7)))))

;; ============================================================================
;; 2. Typed `final: #t` Structural-DAG & Barrier Records
;; ============================================================================

(defstruct mcone-dep-edge
  ((from-hole : :fixnum)
   (to-hole   : :fixnum)
   (kind      : :symbol))  ;; 'symbol-def | 'type-sig | 'cone-hazard | 'explicit
  transparent: #t
  final: #t)

(defstruct mcone-execution-policy
  ((mode                 : :symbol)   ;; 'strict-sequential-zero-ulp | 'spec-parallelizable
   (spec-parallelizable? : :boolean)
   (has-recurrent?       : :boolean)
   (max-parallel-holes   : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-layer
  ((index              : :fixnum)
   (hole-ids           : :s32vector)
   (is-terminal?       : :boolean)
   (requires-reconcile? : :boolean)
   (parallel-admitted? : :boolean))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-certificate
  ((acyclic?                   : :boolean)
   (topo-sound?                : :boolean)
   (intra-stratum-independent? : :boolean)
   (cone-disjoint?             : :boolean)
   (reachability-matrix        : :vector)   ;; vector of n boolean vectors of length n
   (stratum-of-hole            : :s32vector)
   (reason                     : :symbol))  ;; 'certified | 'cyclic | 'invalid-edge | 'topo-violation | 'dependent-stratum | 'cone-interference
  transparent: #t
  final: #t)

(defstruct mcone-stratum-plan
  ((n-holes                   : :fixnum)
   (edges                     : :list)
   (policy                    : mcone-execution-policy)
   (strata                    : :vector)   ;; vector of `mcone-stratum-layer`
   (certificate               : mcone-stratum-certificate)
   (parallel-strata-count     : :fixnum)
   (reconcile-barriers-needed : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-exec-state
  ((plan                         : mcone-stratum-plan)
   (current-stratum              : :fixnum)
   (gdn-reconcile-pending?       : :boolean)
   (parallel-strata-completed    : :fixnum)
   (reconciles-completed         : :fixnum)
   (dependent-launch-rejections  : :fixnum)
   (unreconciled-launch-rejections : :fixnum)
   (seq-policy-rejections        : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 3. Policy Firewall Constructors
;; ============================================================================

(def (make-strict-sequential-policy (has-recurrent? : :boolean := #t))
  => mcone-execution-policy
  (make-mcone-execution-policy 'strict-sequential-zero-ulp #f has-recurrent? 1))

(def (make-spec-parallelizable-policy (has-recurrent? : :boolean := #t)
                                      (req-cap #f))
  => mcone-execution-policy
  (let* ((hw-cap (if has-recurrent? +mcone-gdn-zero-blit-cap+ +mcone-pure-attn-cap+))
         (eff    (if (fixnum? req-cap)
                   (fxmax 1 (fxmin hw-cap (:- req-cap :fixnum)))
                   hw-cap)))
    (make-mcone-execution-policy 'spec-parallelizable #t has-recurrent? eff)))

(def (mcone-policy-effective-cap (pol : mcone-execution-policy)) => :fixnum
  (using (p pol :- mcone-execution-policy)
    (if (not p.spec-parallelizable?)
      1
      (let ((hw-cap (if p.has-recurrent? +mcone-gdn-zero-blit-cap+ +mcone-pure-attn-cap+)))
        (fxmax 1 (fxmin hw-cap p.max-parallel-holes))))))

;; ============================================================================
;; 4. Cone Dependency Derivation & Stratified Template Parsing
;; ============================================================================

;; Derives directed dependency edges `i -> j` (`i < j`) whenever hole `i`'s
;; write cone overlaps hole `j`'s read or write cone.
(def (derive-cone-dependency-edges (holes : :vector)) => :list
  (let ((n (vector-length holes)))
    (let lp-i ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (let* ((hi (:- (vector-ref holes i) typed-hole-spec))
               (wi (typed-hole-spec-write-cone hi)))
          (let lp-j ((j (fx+ i 1)) (acc2 acc))
            (if (fx>= j n)
              (lp-i (fx+ i 1) acc2)
              (let* ((hj (:- (vector-ref holes j) typed-hole-spec))
                     (wj (typed-hole-spec-write-cone hj))
                     (rj (typed-hole-spec-read-cone hj)))
                (if (or (not (fx= (fxand wi rj) 0))
                        (not (fx= (fxand wi wj) 0)))
                  (lp-j (fx+ j 1) (cons (make-mcone-dep-edge i j 'cone-hazard) acc2))
                  (lp-j (fx+ j 1) acc2))))))))))

(def (%find-sub (s : :string) (pat : :string) (from : :fixnum))
  (let ((slen (string-length s))
        (plen (string-length pat)))
    (if (or (fx<= plen 0) (fx> (fx+ from plen) slen))
      #f
      (let lp ((i from))
        (cond
          ((fx> (fx+ i plen) slen) #f)
          ((let cmp ((j 0))
             (cond
               ((fx>= j plen) #t)
               ((char=? (string-ref s (fx+ i j)) (string-ref pat j)) (cmp (fx+ j 1)))
               (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (%split-char (s : :string) (sep : :char)) => :list
  (let ((n (string-length s)))
    (if (fx= n 0)
      '()
      (let lp ((i 0) (start 0) (acc '()))
        (cond
          ((fx>= i n)
           (reverse (cons (substring s start n) acc)))
          ((char=? (string-ref s i) sep)
           (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
          (else (lp (fx+ i 1) start acc)))))))

;; Parses a template with optional dependency annotations:
;;   `{{HOLE:name:contract}}` or `{{HOLE:name:contract:deps=h0,h1}}`
;; Strips `:deps=...` cleanly before delegating to `parse-template-into-hole-dag`
;; and returns `(values mcone-hole-dag dep-edges-list)`.
(def (parse-stratified-hole-template (template : :string)
                                     (regime-name : :symbol := 'coding-edit)
                                     (dred-epoch : :fixnum := 1)
                                     (max-hole-toks : :fixnum := 64))
  (let ((tlen (string-length template))
        (name->id (make-hash-table)))
    (let lp ((pos 0) (hidx 0) (clean-rev '()) (raw-deps-rev '()))
      (let ((mstart (%find-sub template "{{HOLE:" pos)))
        (if (not mstart)
          (let* ((clean-tpl (apply string-append (reverse (cons (substring template pos tlen) clean-rev))))
                 (dag       (parse-template-into-hole-dag clean-tpl regime-name dred-epoch max-hole-toks))
                 (edges-rev '()))
            (for-each
              (lambda (entry)
                (let ((to-id (:- (car entry) :fixnum))
                      (dnames (cdr entry)))
                  (for-each
                    (lambda (dn)
                      (let ((from-id (hash-get name->id dn)))
                        (when (fixnum? from-id)
                          (set! edges-rev
                            (cons (make-mcone-dep-edge (:- from-id :fixnum) to-id 'symbol-def)
                                  edges-rev)))))
                    dnames)))
              (reverse raw-deps-rev))
            (values dag (reverse edges-rev)))
          (let ((mend (%find-sub template "}}" (fx+ mstart 7))))
            (if (not mend)
              (values (parse-template-into-hole-dag template regime-name dred-epoch max-hole-toks) '())
              (let* ((before (substring template pos mstart))
                     (inner  (substring template (fx+ mstart 7) mend))
                     (parts  (%split-char inner #\:))
                     (hname  (if (pair? parts) (car parts) inner))
                     (ckind  (if (and (pair? parts) (pair? (cdr parts))) (cadr parts) "non-empty"))
                     (dep-s  (if (and (pair? parts) (pair? (cdr parts)) (pair? (cddr parts)))
                               (caddr parts)
                               #f))
                     (dlist  (if (and (string? dep-s) (string-prefix? "deps=" dep-s))
                               (%split-char (substring dep-s 5 (string-length dep-s)) #\,)
                               '()))
                     (clean-m (string-append "{{HOLE:" hname ":" ckind "}}")))
                (hash-put! name->id hname hidx)
                (lp (fx+ mend 2)
                    (fx+ hidx 1)
                    (cons clean-m (cons before clean-rev))
                    (if (pair? dlist)
                      (cons (cons hidx dlist) raw-deps-rev)
                      raw-deps-rev))))))))))

;; ============================================================================
;; 5. Exact Transitive Closure, Independence Certificate & Stratum Compiler
;; ============================================================================

(def (%edges-valid? (n-holes : :fixnum) (edges : :list)) => :boolean
  (let lp ((xs edges))
    (cond
      ((null? xs) #t)
      ((not (mcone-dep-edge? (car xs))) #f)
      (else
       (let* ((e (:- (car xs) mcone-dep-edge))
              (u (mcone-dep-edge-from-hole e))
              (v (mcone-dep-edge-to-hole e)))
         (if (or (fx< u 0) (fx>= u n-holes) (fx< v 0) (fx>= v n-holes) (fx= u v))
           #f
           (lp (cdr xs))))))))

;; Computes exact reachability matrix via Floyd-Warshall over boolean vectors.
;; Returns `(values reach-matrix acyclic?)`.
(def (compute-dag-reachability (n-holes : :fixnum) (edges : :list))
  (let ((mat (make-vector (fxmax 0 n-holes) #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n-holes))
      (vector-set! mat i (make-vector n-holes #f)))
    (for-each
      (lambda (e)
        (let* ((de (:- e mcone-dep-edge))
               (u  (mcone-dep-edge-from-hole de))
               (v  (mcone-dep-edge-to-hole de)))
          (when (and (fx>= u 0) (fx< u n-holes) (fx>= v 0) (fx< v n-holes))
            (vector-set! (:- (vector-ref mat u) :vector) v #t))))
      edges)
    (do ((k 0 (fx+ k 1))) ((fx>= k n-holes))
      (let ((row-k (:- (vector-ref mat k) :vector)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n-holes))
          (let ((row-i (:- (vector-ref mat i) :vector)))
            (when (vector-ref row-i k)
              (do ((j 0 (fx+ j 1))) ((fx>= j n-holes))
                (when (vector-ref row-k j)
                  (vector-set! row-i j #t))))))))
    (let ((acyclic?
           (let chk ((i 0))
             (cond
               ((fx>= i n-holes) #t)
               ((vector-ref (:- (vector-ref mat i) :vector) i) #f)
               (else (chk (fx+ i 1)))))))
      (values mat acyclic?))))

(def (dag-reachable? (reach : :vector) (u : :fixnum) (v : :fixnum)) => :boolean
  (let ((n (vector-length reach)))
    (if (or (fx< u 0) (fx>= u n) (fx< v 0) (fx>= v n))
      #f
      (and (vector-ref (:- (vector-ref reach u) :vector) v) #t))))

;; Certifies that a candidate `stratum-of-hole` assignment satisfies:
;;   1. Acyclicity (zero cycles in `edges`),
;;   2. Strict topological order: `u -> v => stratum(u) < stratum(v)`,
;;   3. Mutual DAG unreachability for all distinct `u, v` with `stratum(u) = stratum(v)`,
;;   4. Optional space-like write-cone disjointness within every multi-hole stratum.
(def (certify-mcone-stratum-independence (n-holes : :fixnum)
                                         (edges : :list)
                                         (stratum-of-hole : :s32vector)
                                         (holes-opt #f))
  => mcone-stratum-certificate
  (if (or (fx< n-holes 0)
          (not (fx= (s32vector-length stratum-of-hole) n-holes))
          (not (%edges-valid? n-holes edges)))
    (make-mcone-stratum-certificate #f #f #f #f (vector) stratum-of-hole 'invalid-edge)
    (let-values (((reach acyclic?) (compute-dag-reachability n-holes edges)))
      (if (not acyclic?)
        (make-mcone-stratum-certificate #f #f #f #f reach stratum-of-hole 'cyclic)
        (let* ((topo-ok?
                (let lp ((xs edges))
                  (if (null? xs)
                    #t
                    (let* ((e (:- (car xs) mcone-dep-edge))
                           (u (mcone-dep-edge-from-hole e))
                           (v (mcone-dep-edge-to-hole e)))
                      (if (fx< (s32vector-ref stratum-of-hole u)
                               (s32vector-ref stratum-of-hole v))
                        (lp (cdr xs))
                        #f)))))
               (indep-ok?
                (let lp-i ((i 0))
                  (if (fx>= i n-holes)
                    #t
                    (let lp-j ((j (fx+ i 1)))
                      (cond
                        ((fx>= j n-holes) (lp-i (fx+ i 1)))
                        ((and (fx= (s32vector-ref stratum-of-hole i)
                                   (s32vector-ref stratum-of-hole j))
                              (or (dag-reachable? reach i j)
                                  (dag-reachable? reach j i)))
                         #f)
                        (else (lp-j (fx+ j 1))))))))
               (cone-ok?
                (if (not (and (vector? holes-opt) (fx= (vector-length holes-opt) n-holes)))
                  #t
                  (let lp-i ((i 0))
                    (if (fx>= i n-holes)
                      #t
                      (let* ((hi (:- (vector-ref holes-opt i) typed-hole-spec))
                             (wi (typed-hole-spec-write-cone hi))
                             (ri (typed-hole-spec-read-cone hi)))
                        (let lp-j ((j (fx+ i 1)))
                          (cond
                            ((fx>= j n-holes) (lp-i (fx+ i 1)))
                            ((fx= (s32vector-ref stratum-of-hole i)
                                  (s32vector-ref stratum-of-hole j))
                             (let* ((hj (:- (vector-ref holes-opt j) typed-hole-spec))
                                    (wj (typed-hole-spec-write-cone hj))
                                    (rj (typed-hole-spec-read-cone hj)))
                               (if (or (fx= wi 0)
                                       (fx= wj 0)
                                       (not (fx= (fxand wi wj) 0))
                                       (not (fx= (fxand wi rj) 0))
                                       (not (fx= (fxand wj ri) 0)))
                                 #f
                                 (lp-j (fx+ j 1)))))
                            (else (lp-j (fx+ j 1)))))))))))
          (cond
            ((not topo-ok?)
             (make-mcone-stratum-certificate #t #f indep-ok? cone-ok? reach stratum-of-hole 'topo-violation))
            ((not indep-ok?)
             (make-mcone-stratum-certificate #t #t #f cone-ok? reach stratum-of-hole 'dependent-stratum))
            ((not cone-ok?)
             (make-mcone-stratum-certificate #t #t #t #f reach stratum-of-hole 'cone-interference))
            (else
             (make-mcone-stratum-certificate #t #t #t #t reach stratum-of-hole 'certified))))))))

(def (%list->s32vector (xs : :list)) => :s32vector
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (pair? cur)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

;; Splits a list of independent hole IDs into bounded chunks of length `<= cap`.
(def (%chunk-hole-ids (ids : :list) (cap : :fixnum)) => :list
  (let ((c (fxmax 1 cap)))
    (let lp ((rem ids) (chunks-rev '()))
      (if (null? rem)
        (reverse chunks-rev)
        (let take ((xs rem) (k 0) (cur-rev '()))
          (if (or (null? xs) (fx>= k c))
            (lp xs (cons (reverse cur-rev) chunks-rev))
            (take (cdr xs) (fx+ k 1) (cons (car xs) cur-rev))))))))

;; Compiles a Structural-DAG Hole-Stratum execution plan via Kahn's longest-path
;; topological stratification, bounded micro-stratum partitioning (`<= 8` GDN /
;; `<= 16` pure-attn, or `1` under strict sequential policy), and full certificate.
(def (compile-mcone-stratum-plan (n-holes : :fixnum)
                                 (edges : :list)
                                 (policy : mcone-execution-policy := (make-strict-sequential-policy #t))
                                 (holes-opt #f))
  => mcone-stratum-plan
  (let* ((n       (fxmax 0 n-holes))
         (eff-cap (mcone-policy-effective-cap policy))
         (par-ok? (mcone-execution-policy-spec-parallelizable? policy)))
    (unless par-ok?
      (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 5 1))
    (if (fx= n 0)
      (let ((cert (make-mcone-stratum-certificate #t #t #t #t (vector) (make-s32vector 0 0) 'certified)))
        (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 0 1)
        (make-mcone-stratum-plan 0 '() policy (vector) cert 0 0))
      (if (not (%edges-valid? n edges))
        (let ((cert (make-mcone-stratum-certificate #f #f #f #f (vector) (make-s32vector n -1) 'invalid-edge)))
          (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 1 1)
          (make-mcone-stratum-plan n edges policy (vector) cert 0 0))
        ;; Kahn's algorithm with exact longest-path depth assignment
        (let ((indeg (make-s32vector n 0))
              (adj   (make-vector n '()))
              (depth (make-s32vector n 0)))
          (for-each
            (lambda (e)
              (let* ((de (:- e mcone-dep-edge))
                     (u  (mcone-dep-edge-from-hole de))
                     (v  (mcone-dep-edge-to-hole de)))
                (vector-set! adj u (cons v (vector-ref adj u)))
                (s32vector-set! indeg v (fx+ (s32vector-ref indeg v) 1))))
            edges)
          (let ((ready
                 (let lp ((i (fx- n 1)) (acc '()))
                   (if (fx< i 0)
                     acc
                     (lp (fx- i 1)
                         (if (fx= (s32vector-ref indeg i) 0) (cons i acc) acc)))))
                (visited 0))
            (let bfs ((q ready))
              (when (pair? q)
                (let* ((u  (:- (car q) :fixnum))
                       (du (s32vector-ref depth u))
                       (nq (cdr q)))
                  (set! visited (fx+ visited 1))
                  (let relax ((vs (vector-ref adj u)) (q2 nq))
                    (if (null? vs)
                      (bfs q2)
                      (let* ((v   (:- (car vs) :fixnum))
                             (nd  (fx+ du 1))
                             (rem (fx- (s32vector-ref indeg v) 1)))
                        (when (fx> nd (s32vector-ref depth v))
                          (s32vector-set! depth v nd))
                        (s32vector-set! indeg v rem)
                        (relax (cdr vs) (if (fx= rem 0) (append q2 (list v)) q2))))))))
            (if (not (fx= visited n))
              (let ((cert (certify-mcone-stratum-independence n edges depth holes-opt)))
                (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 1 1)
                (make-mcone-stratum-plan n edges policy (vector) cert 0 0))
              ;; Group holes by topological depth, then partition each level by `eff-cap`
              (let* ((max-d
                      (let lp ((i 0) (md 0))
                        (if (fx>= i n) md (lp (fx+ i 1) (fxmax md (s32vector-ref depth i))))))
                     (buckets (make-vector (fx+ max-d 1) '())))
                (do ((i (fx- n 1) (fx- i 1))) ((fx< i 0))
                  (let ((d (s32vector-ref depth i)))
                    (vector-set! buckets d (cons i (vector-ref buckets d)))))
                (let* ((micro-lists
                        (let lp ((d 0) (acc-rev '()))
                          (if (fx> d max-d)
                            (reverse acc-rev)
                            (let ((chunks (%chunk-hole-ids (vector-ref buckets d) eff-cap)))
                              (lp (fx+ d 1) (append (reverse chunks) acc-rev))))))
                       (n-strata (length micro-lists))
                       (final-stratum (make-s32vector n 0))
                       (layers   (make-vector n-strata #f))
                       (par-cnt  0)
                       (rec-cnt  0))
                  (let build ((ls micro-lists) (idx 0))
                    (when (pair? ls)
                      (let* ((ids       (car ls))
                             (hvec      (%list->s32vector ids))
                             (width     (s32vector-length hvec))
                             (term?     (fx= idx (fx- n-strata 1)))
                             (par-lay?  (and par-ok? (fx> width 1)))
                             ;; Non-terminal parallel strata MUST reconcile canonical GDN/KV state
                             ;; before stratum `idx + 1` launches; terminal strata need 0 reconcile.
                             (req-rec?  (and (not term?) par-lay?)))
                        (for-each (lambda (hid) (s32vector-set! final-stratum (:- hid :fixnum) idx)) ids)
                        (when par-lay? (set! par-cnt (fx+ par-cnt 1)))
                        (when req-rec? (set! rec-cnt (fx+ rec-cnt 1)))
                        (vector-set! layers idx
                          (make-mcone-stratum-layer idx hvec term? req-rec? par-lay?))
                        (build (cdr ls) (fx+ idx 1)))))
                  (let ((cert (certify-mcone-stratum-independence n edges final-stratum holes-opt)))
                    (if (eq? (mcone-stratum-certificate-reason cert) 'certified)
                      (begin
                        (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 0 1)
                        (make-mcone-stratum-plan n edges policy layers cert par-cnt rec-cnt))
                      (begin
                        (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 1 1)
                        (make-mcone-stratum-plan n edges policy (vector) cert 0 0)))))))))))))

;; ============================================================================
;; 6. Runtime Inter-Stratum Reconcile Barrier & Conservation Law
;; ============================================================================

(def (create-mcone-stratum-exec-state (plan : mcone-stratum-plan))
  => mcone-stratum-exec-state
  (make-mcone-stratum-exec-state plan 0 #f 0 0 0 0 0))

;; Validates whether `req-hole-ids` may launch concurrently at `stratum-idx`.
;; Enforces:
;;   1. Certified acyclic DAG,
;;   2. Zero unreconciled prior recurrent stratum (`gdn-reconcile-pending? = #f`),
;;   3. Explicit `spec-parallelizable?` policy firewall when width > 1,
;;   4. Hardware hole-width cap (`<= 8` GDN, `<= 16` pure-attn),
;;   5. Mutual DAG unreachability across every pair in `req-hole-ids`.
;; Returns `(values admitted? reason-symbol)`.
(def (mcone-stratum-admit-parallel-launch? (st : mcone-stratum-exec-state)
                                           (stratum-idx : :fixnum)
                                           (req-hole-ids : :s32vector))
  (using (s st :- mcone-stratum-exec-state)
    (let* ((plan   s.plan)
           (cert   (mcone-stratum-plan-certificate plan))
           (pol    (mcone-stratum-plan-policy plan))
           (reach  (mcone-stratum-certificate-reachability-matrix cert))
           (n-req  (s32vector-length req-hole-ids))
           (n-tot  (mcone-stratum-plan-n-holes plan))
           (cap    (mcone-policy-effective-cap pol)))
      (cond
        ((not (eq? (mcone-stratum-certificate-reason cert) 'certified))
         (values #f 'uncertified-dag))
        ((or (fx<= n-req 0) (fx< stratum-idx 0))
         (values #f 'invalid-request))
        (s.gdn-reconcile-pending?
         (set! s.unreconciled-launch-rejections (fx+ s.unreconciled-launch-rejections 1))
         (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 4 1)
         (values #f 'reconcile-pending))
        ((and (fx> n-req 1) (not (mcone-execution-policy-spec-parallelizable? pol)))
         (set! s.seq-policy-rejections (fx+ s.seq-policy-rejections 1))
         (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 5 1)
         (values #f 'strict-sequential-policy))
        ((fx> n-req cap)
         (values #f 'exceeds-hardware-cap))
        (else
         ;; Verify every hole ID is in bounds and all pairs are mutually unreachable
         (let ((dep-fail?
                (let lp-i ((i 0))
                  (if (fx>= i n-req)
                    #f
                    (let ((u (s32vector-ref req-hole-ids i)))
                      (if (or (fx< u 0) (fx>= u n-tot))
                        #t
                        (let lp-j ((j (fx+ i 1)))
                          (if (fx>= j n-req)
                            (lp-i (fx+ i 1))
                            (let ((v (s32vector-ref req-hole-ids j)))
                              (if (or (fx= u v)
                                      (dag-reachable? reach u v)
                                      (dag-reachable? reach v u))
                                #t
                                (lp-j (fx+ j 1))))))))))))
           (if dep-fail?
             (begin
               (set! s.dependent-launch-rejections (fx+ s.dependent-launch-rejections 1))
               (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 3 1)
               (values #f 'dependent-holes))
             (begin
               (when (fx> n-req 1)
                 (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 2 1))
               (values #t 'admitted)))))))))

(def (mcone-stratum-begin-layer! (st : mcone-stratum-exec-state)
                                 (layer : mcone-stratum-layer))
  (using ((s st :- mcone-stratum-exec-state)
          (ly layer :- mcone-stratum-layer))
    (mcone-stratum-admit-parallel-launch? s ly.index ly.hole-ids)))

;; Completes a stratum layer. For non-terminal parallel strata, arms the
;; mandatory canonical-order GDN/KV reconcile barrier (`gdn-reconcile-pending? = #t`).
;; For terminal strata, zero reconcile is required.
(def (mcone-stratum-complete-layer! (st : mcone-stratum-exec-state)
                                    (layer : mcone-stratum-layer))
  => :void
  (using ((s st :- mcone-stratum-exec-state)
          (ly layer :- mcone-stratum-layer))
    (when ly.parallel-admitted?
      (set! s.parallel-strata-completed (fx+ s.parallel-strata-completed 1)))
    (cond
      (ly.is-terminal?
       (set! s.gdn-reconcile-pending? #f)
       (set! s.current-stratum (fx+ ly.index 1))
       (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 7 1))
      (ly.requires-reconcile?
       (set! s.gdn-reconcile-pending? #t))
      (else
       (set! s.gdn-reconcile-pending? #f)
       (set! s.current-stratum (fx+ ly.index 1))))
    (void)))

;; Clears the inter-stratum reconcile barrier after canonical-order batched
;; GDN/KV prefill has committed stratum `k` onto the GPU state.
(def (mcone-stratum-record-reconcile! (st : mcone-stratum-exec-state)) => :boolean
  (using (s st :- mcone-stratum-exec-state)
    (if (not s.gdn-reconcile-pending?)
      #f
      (begin
        (set! s.gdn-reconcile-pending? #f)
        (set! s.reconciles-completed (fx+ s.reconciles-completed 1))
        (set! s.current-stratum (fx+ s.current-stratum 1))
        (telemetry-sink-record-slot! default-mcone-stratum-telemetry-sink 6 1)
        #t))))

;; Parallel M-Cone Stratum Speedup Conservation Law:
;;   `T * tBatch + tReconcile < H * T * tB1`
;; (for terminal strata `tReconcile = 0`, simplifies to `tBatch < H * tB1`).
(def (mcone-stratum-beats-sequential? (h : :fixnum)
                                      (t-len : :fixnum)
                                      (t-b1 : :number)
                                      (t-batch : :number)
                                      (t-reconcile : :number := 0))
  => :boolean
  (and (fx> h 1)
       (fx> t-len 0)
       (> t-b1 0)
       (< (+ (* t-len t-batch) t-reconcile)
          (* h t-len t-b1))))

;; ============================================================================
;; 7. Declarative POO Prototype (`StructuralDagMconeScheduler.`)
;; ============================================================================

(.def (StructuralDagMconeScheduler. self)
  feature-name:                'structural-dag-mcone-scheduler
  dag-independence-required?:  #t
  policy-gated?:               #t
  gdn-zero-blit-max-holes:     +mcone-gdn-zero-blit-cap+
  pure-attn-max-holes:         +mcone-pure-attn-cap+
  inter-stratum-reconcile?:    #t
  compile-plan:                compile-mcone-stratum-plan
  certify-independence:        certify-mcone-stratum-independence
  admit-launch?:               mcone-stratum-admit-parallel-launch?
  beats-sequential?:           mcone-stratum-beats-sequential?)
