;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Static NPU Hardware Redline Verifier (`compiler/abi/c/npu-audit.ss`):
;;;   1. Multi-Pool On-Chip SRAM Vector Budget Accounting (`c-tree-static-sram-pools`,
;;;      `c-tree-audit-sram-pools`): tracks separate `(ub, l1, l0a, l0b, l0c, shared)`
;;;      pools with `double-buffer` (1 or 2) multiplier against per-pool NPU caps
;;;      (default Ascend 910B single-core: UB 192 KiB, L1 512 KiB, L0A 64 KiB,
;;;      L0B 64 KiB, L0C 128 KiB).
;;;   2. Linear Directed Pipeline Event-Pairing & Deadlock-Freedom Audit
;;;      (`c-tree-audit-npu-pipe-deadlock-report`, `c-tree-audit-npu-pipe-deadlock-free?`):
;;;      - 1:1 linear conservation of `SetFlag`/`WaitFlag` per `(src-pipe, dst-pipe, ev-id)`
;;;        with ping-pong `ev-id in {0, 1}` non-reentrancy.
;;;      - 1:1 linear conservation of `AllocTensor`/`FreeTensor` and `EnQue`/`DeQue`.
;;;      - Control-flow branch confluence (`IfStmt`) and loop-invariant balance (`ForStmt`/`WhileStmt`).
;;;      - Cross-core `1 AIC : 2 AIV` `CrossCoreSetFlag`/`CrossCoreWaitFlag` pairing balance.
;;;      - Optional rejection of throughput-destroying global `pipe_barrier(PIPE_ALL)`.
;;;   Zero `:gerbil-parser` or `:clan/poo` runtime imports (AOT Actor-Fanout safe).

(declare (block) (standard-bindings) (extended-bindings))

(import "./tree.ss")

(export
  +c-npu-910b-sram-pools-bytes+
  (struct-out npu-sram-pool-report)
  c-tree-static-sram-pools
  c-tree-audit-sram-pools
  c-tree-audit-npu-pipe-deadlock-report
  c-tree-audit-npu-pipe-deadlock-free?
  c-tree-audit-npu-hygiene-report
  c-tree-audit-npu-hygiene-clean?
  c-npu-audit-sealed?)

;; Default single-core Ascend 910B multi-pool SRAM budgets (bytes).
(def +c-npu-910b-sram-pools-bytes+
  '((ub  . 196608)
    (l1  . 524288)
    (l0a . 65536)
    (l0b . 65536)
    (l0c . 131072)))

(def +c-npu-valid-pipe-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t))
              '(PIPE_S PIPE_V PIPE_M PIPE_MTE1 PIPE_MTE2 PIPE_MTE3 PIPE_FIX))
    ht))

(def +c-npu-scalar-bytes-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s 1)) '(bool char uchar int8_t uint8_t))
    (for-each (lambda (s) (hash-put! ht s 2)) '(short ushort int16_t uint16_t half __half float16_t))
    (for-each (lambda (s) (hash-put! ht s 4)) '(int uint int32_t uint32_t float half2 f16vec2 uchar4 char4))
    (for-each (lambda (s) (hash-put! ht s 8)) '(long ulong int64_t uint64_t double float2 uint2 int2 half4 f16vec4 ushort4 short4))
    (for-each (lambda (s) (hash-put! ht s 16)) '(float4 vec4 uint4 int4 half8 ulong2 long2))
    ht))

(def (c-npu-audit-sealed?) => :boolean
  (fx= (hash-length +c-npu-valid-pipe-set+) 7))

(def (%npu-parse-uint (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((cp (char->integer (string-ref s i))))
          (if (and (fx>= cp 48) (fx<= cp 57))
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
            acc))))))

(def (%npu-parse-int-strict (s : :string))
  (let ((n (string-length s)))
    (if (fx= n 0)
      #f
      (let* ((neg? (char=? (string-ref s 0) #\-))
             (start (if neg? 1 0)))
        (if (fx>= start n)
          #f
          (let lp ((i start) (acc 0))
            (if (fx>= i n)
              (if neg? (fx- 0 acc) acc)
              (let ((cp (char->integer (string-ref s i))))
                (if (and (fx>= cp 48) (fx<= cp 57))
                  (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
                  #f)))))))))

(def (%first-child-of-field cs fname)
  (let ((f (c-find-field cs fname)))
    (and f (pair? (c-field-children f)) (car (c-field-children f)))))

(def (%call-callee node)
  (and (c-node-of? node 'CallExpr)
       (let ((c0 (%first-child-of-field (c-node-children node) 'callee)))
         (cond ((c-node-of? c0 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children c0) 'name)))
               ((c-tok? c0) (string->symbol (c-tok-lexeme c0)))
               (else #f)))))

(def (%call-args node)
  (if (c-node-of? node 'CallExpr)
    (let lp ((cs (c-node-children node)) (acc '()))
      (cond ((null? cs) (reverse acc))
            ((and (c-field-of? (car cs) 'argument) (pair? (c-field-children (car cs))))
             (lp (cdr cs) (cons (car (c-field-children (car cs))) acc)))
            (else (lp (cdr cs) acc))))
    '()))

(def (%arg->sym n)
  (cond
    ((c-node-of? n 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children n) 'name)))
    ((c-node-of? n 'GroupedExpr)
     (let ((x (%first-child-of-field (c-node-children n) 'expr))) (and x (%arg->sym x))))
    ((c-tok? n) (string->symbol (c-tok-lexeme n)))
    (else #f)))

(def (%arg->int n)
  (cond
    ((c-node-of? n 'NumberExpr)
     (let ((lx (c-field-first-lex (c-find-field (c-node-children n) 'value))))
       (and lx (%npu-parse-int-strict lx))))
    ((c-node-of? n 'UnaryExpr)
     (let* ((cs (c-node-children n))
            (op (c-field-first-lex (c-find-field cs 'operator)))
            (opnd (%first-child-of-field cs 'operand))
            (v (and opnd (%arg->int opnd))))
       (if (and (equal? op "-") v) (fx- 0 v) v)))
    ((c-node-of? n 'GroupedExpr)
     (let ((x (%first-child-of-field (c-node-children n) 'expr))) (and x (%arg->int x))))
    (else #f)))

;; ---------------------------------------------------------------------------
;; 1. Multi-Pool On-Chip SRAM Accounting (`ub / l1 / l0a / l0b / l0c / shared`)
;; ---------------------------------------------------------------------------

(defstruct npu-sram-pool-report
  ((admitted?            : :boolean)
   (double-buffer        : :fixnum)
   (pool-usage-bytes     : :list)
   (pool-budget-bytes    : :list)
   (overflow-pools       : :list)
   (peak-utilization-bps : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#npu-sram-pool-report)

(def (%space-sym->pool (sp : :symbol)) => :symbol
  (case sp
    ((__ubuf__) 'ub)
    ((__cbuf__) 'l1)
    ((__ca__)   'l0a)
    ((__cb__)   'l0b)
    ((__cc__)   'l0c)
    (else       'shared)))

(def (%add-pool-bytes! tbl (pool : :symbol) (bytes : :fixnum))
  (hash-put! tbl pool (fx+ (hash-ref tbl pool 0) bytes)))

(def (%accum-node-sram-pools! x tbl)
  (cond
    ((c-node-of? x 'SharedDecl)
     (let* ((cs   (c-node-children x))
            (sp   (or (c-field-first-sym (c-find-field cs 'space)) 'threadgroup))
            (ety  (c-field-first-sym (c-find-field cs 'elem-type)))
            (tail (let lp ((r cs))
                    (cond ((null? r) #f)
                          ((c-node-of? (car r) 'SharedArrayTail) (car r))
                          (else (lp (cdr r)))))))
       (when (and ety tail)
         (let* ((tcs (c-node-children tail))
                (d0l (c-field-first-lex (c-find-field tcs 'dim0)))
                (d1l (c-field-first-lex (c-find-field tcs 'dim1)))
                (d0  (if d0l (%npu-parse-uint d0l) 0))
                (d1  (if d1l (%npu-parse-uint d1l) 1))
                (eb  (hash-ref +c-npu-scalar-bytes-lut+ ety 4))
                (tot (fx* (fx* d0 d1) eb)))
           (%add-pool-bytes! tbl (%space-sym->pool sp) tot)))))
    ((c-node-of? x 'IfStmt)
     (let* ((cs (c-node-children x))
            (tf (c-find-field cs 'then-body))
            (ef (c-find-field cs 'else-body)))
       (if (and tf ef (pair? (c-field-children ef)))
         ;; Mutually exclusive if/else (including physical AIV0/AIV1 sub-core
         ;; dispatch): per-core SRAM usage is max(then, else), not sum.
         (let ((t-tbl (make-hash-table-eq))
               (e-tbl (make-hash-table-eq)))
           (for-each (lambda (ch) (%accum-node-sram-pools! ch t-tbl)) (c-field-children tf))
           (for-each (lambda (ch) (%accum-node-sram-pools! ch e-tbl)) (c-field-children ef))
           (for-each
             (lambda (p)
               (let ((m (fxmax (hash-ref t-tbl p 0) (hash-ref e-tbl p 0))))
                 (when (fx> m 0) (%add-pool-bytes! tbl p m))))
             '(ub l1 l0a l0b l0c shared)))
         (for-each (lambda (ch) (%accum-node-sram-pools! ch tbl)) cs))))
    ((c-node? x)  (for-each (lambda (ch) (%accum-node-sram-pools! ch tbl)) (c-node-children x)))
    ((c-field? x) (for-each (lambda (ch) (%accum-node-sram-pools! ch tbl)) (c-field-children x)))))

(def (%kernel-sram-pools kdecl)
  (let ((tbl (make-hash-table-eq)))
    (%accum-node-sram-pools! kdecl tbl)
    tbl))

(def (c-tree-static-sram-pools (unit : c-node)) => :list
  (let ((peak (make-hash-table-eq)))
    (def (merge-max! tbl)
      (hash-for-each
        (lambda (k v)
          (when (fx> v (hash-ref peak k 0))
            (hash-put! peak k v)))
        tbl))
    (if (c-node-of? unit 'TranslationUnit)
      (for-each
        (lambda (it)
          (when (or (c-node-of? it 'KernelDecl) (c-node-of? it 'InlineFnDecl))
            (merge-max! (%kernel-sram-pools it))))
        (c-node-children unit))
      (merge-max! (%kernel-sram-pools unit)))
    (map (lambda (p) (cons p (hash-ref peak p 0)))
         '(ub l1 l0a l0b l0c shared))))

(def (c-tree-audit-sram-pools
       (unit : c-node)
       pool-budgets:  (budgets +c-npu-910b-sram-pools-bytes+)
       double-buffer: (db : :fixnum := 1))
  => npu-sram-pool-report
  (unless (and (list? budgets) (fixnum? db) (or (fx= db 1) (fx= db 2)))
    (error "c-tree-audit-sram-pools: budgets must be alist and double-buffer in {1, 2}" budgets db))
  (let* ((raw-usage (c-tree-static-sram-pools unit))
         (eff-usage (map (lambda (kv) (cons (car kv) (fx* (cdr kv) db))) raw-usage))
         (overflows '())
         (peak-bps  0))
    (for-each
      (lambda (kv)
        (let* ((pool (car kv))
               (used (cdr kv))
               (bpair (assq pool budgets)))
          (when (and bpair (fixnum? (cdr bpair)))
            (let ((cap (cdr bpair)))
              (when (fx< cap 0)
                (error "c-tree-audit-sram-pools: negative pool budget" pool cap))
              (when (fx> used cap)
                (set! overflows (cons (list pool used cap) overflows)))
              (when (fx> cap 0)
                (let ((bps (quotient (* used 10000) cap)))
                  (when (fx> bps peak-bps) (set! peak-bps bps))))))))
      eff-usage)
    (make-npu-sram-pool-report
      (null? overflows)
      db
      eff-usage
      budgets
      (reverse overflows)
      peak-bps)))

;; ---------------------------------------------------------------------------
;; 2. Linear Directed Pipeline Event-Pairing & Deadlock-Freedom Audit
;; ---------------------------------------------------------------------------

(def (%alist-copy al)
  (map (lambda (p) (cons (car p) (cdr p))) al))

(def (%alist-equal? a b) => :boolean
  (if (and (fx= (length a) (length b))
           (let lp ((xs a))
             (cond ((null? xs) #t)
                   ((let ((hit (assoc (caar xs) b)))
                      (and hit (equal? (cdr hit) (cdar xs))))
                    (lp (cdr xs)))
                   (else #f))))
    #t #f))

(def (%state-diff-keys a b)
  (let ((diffs '()))
    (for-each
      (lambda (p)
        (let ((hit (assoc (car p) b)))
          (unless (and hit (equal? (cdr hit) (cdr p)))
            (set! diffs (cons (car p) diffs)))))
      a)
    (for-each
      (lambda (p)
        (unless (assoc (car p) a)
          (set! diffs (cons (car p) diffs))))
      b)
    (reverse diffs)))

(def (%cond-core-role cond-field)
  (and cond-field
       (pair? (c-field-children cond-field))
       (let ((c0 (car (c-field-children cond-field))))
         (cond
           ((c-node-of? c0 'CallExpr)
            (let ((nm (%call-callee c0)))
              (cond ((eq? nm 'ASCEND_IS_AIC) 'aic)
                    ((eq? nm 'ASCEND_IS_AIV) 'aiv)
                    (else #f))))
           ((c-node-of? c0 'IdentExpr)
            (let ((nm (c-field-first-sym (c-find-field (c-node-children c0) 'name))))
              (cond ((eq? nm 'ASCEND_IS_AIC) 'aic)
                    ((eq? nm 'ASCEND_IS_AIV) 'aiv)
                    (else #f))))
           (else #f)))))

(def (%cond-has-subblock-zero? cond-field) => :boolean
  (if (not cond-field)
    #f
    (let ((saw-sub? #f) (saw-zero? #f))
      (def (scan x)
        (cond
          ((c-tok? x)
           (let ((lx (c-tok-lexeme x)))
             (cond ((string=? lx "GetSubBlockIdx") (set! saw-sub? #t))
                   ((string=? lx "0")              (set! saw-zero? #t)))))
          ((c-node? x)  (for-each scan (c-node-children x)))
          ((c-field? x) (for-each scan (c-field-children x)))))
      (scan cond-field)
      (and saw-sub? saw-zero?))))

(def (c-tree-audit-npu-pipe-deadlock-report
       (unit : c-node)
       forbid-pipe-all?: (forbid-pipe-all? : :boolean := #t))
  => :list
  (let ((violations '()))
    (def (violate! kind detail)
      (set! violations (cons (list kind detail) violations)))
    (def (audit-kernel kdecl)
      ;; Linear event state = (flags-alist allocs-alist enques-alist)
      ;; Cross-core ledger  = (aic / aiv / aiv0 / aiv1 / any sets & waits)
      (let ((aic-sets '())  (aic-waits '())
            (aiv-sets '())  (aiv-waits '())
            (aiv0-sets '()) (aiv0-waits '())
            (aiv1-sets '()) (aiv1-waits '())
            (any-sets '())  (any-waits '()))
        (def (handle-call! cnode st core-role)
          (let* ((cn    (%call-callee cnode))
                 (args  (%call-args cnode))
                 (flags (vector-ref st 0))
                 (alloc (vector-ref st 1))
                 (enq   (vector-ref st 2)))
            (cond
              ((eq? cn 'pipe_barrier)
               (let ((arg0 (and (pair? args) (%arg->sym (car args)))))
                 (when (and forbid-pipe-all? (or (not arg0) (eq? arg0 'PIPE_ALL)))
                   (violate! 'pipe-all-throughput-hazard (or arg0 'PIPE_ALL)))))
              ((eq? cn 'SetFlag)
               (if (not (fx= (length args) 3))
                 (violate! 'pipe-flag-malformed-arity (list 'SetFlag (length args)))
                 (let ((sp (%arg->sym (list-ref args 0)))
                       (dp (%arg->sym (list-ref args 1)))
                       (ev (%arg->int (list-ref args 2))))
                   (cond
                     ((not (and sp dp (hash-ref +c-npu-valid-pipe-set+ sp #f)
                                (hash-ref +c-npu-valid-pipe-set+ dp #f)))
                      (violate! 'pipe-flag-invalid-pipe (list sp dp)))
                     ((eq? sp dp)
                      (violate! 'pipe-flag-self-edge sp))
                     ((not (and ev (fx>= ev 0) (fx<= ev 1)))
                      (violate! 'pipe-flag-invalid-event-id (list sp dp ev)))
                     (else
                      (let ((key (list sp dp ev)))
                        (if (assoc key flags)
                          (violate! 'pipe-flag-reentry key)
                          (vector-set! st 0 (cons (cons key #t) flags)))))))))
              ((eq? cn 'WaitFlag)
               (if (not (fx= (length args) 3))
                 (violate! 'pipe-flag-malformed-arity (list 'WaitFlag (length args)))
                 (let ((sp (%arg->sym (list-ref args 0)))
                       (dp (%arg->sym (list-ref args 1)))
                       (ev (%arg->int (list-ref args 2))))
                   (cond
                     ((not (and sp dp (hash-ref +c-npu-valid-pipe-set+ sp #f)
                                (hash-ref +c-npu-valid-pipe-set+ dp #f)))
                      (violate! 'pipe-flag-invalid-pipe (list sp dp)))
                     ((not (and ev (fx>= ev 0) (fx<= ev 1)))
                      (violate! 'pipe-flag-invalid-event-id (list sp dp ev)))
                     (else
                      (let ((key (list sp dp ev)))
                        (if (not (assoc key flags))
                          (violate! 'pipe-flag-unmatched-wait key)
                          (vector-set! st 0 (filter (lambda (p) (not (equal? (car p) key))) flags)))))))))
              ((eq? cn 'AllocTensor)
               (if (fx< (length args) 2)
                 (violate! 'tque-malformed-arity (list 'AllocTensor (length args)))
                 (let ((key (list (%arg->sym (list-ref args 0)) (%arg->sym (list-ref args 1)))))
                   (if (assoc key alloc)
                     (violate! 'tque-double-alloc key)
                     (vector-set! st 1 (cons (cons key #t) alloc))))))
              ((eq? cn 'FreeTensor)
               (if (fx< (length args) 2)
                 (violate! 'tque-malformed-arity (list 'FreeTensor (length args)))
                 (let ((key (list (%arg->sym (list-ref args 0)) (%arg->sym (list-ref args 1)))))
                   (if (not (assoc key alloc))
                     (violate! 'tque-unmatched-free key)
                     (vector-set! st 1 (filter (lambda (p) (not (equal? (car p) key))) alloc))))))
              ((eq? cn 'EnQue)
               (if (fx< (length args) 2)
                 (violate! 'tque-malformed-arity (list 'EnQue (length args)))
                 (let ((key (list (%arg->sym (list-ref args 0)) (%arg->sym (list-ref args 1)))))
                   (if (assoc key enq)
                     (violate! 'tque-double-enque key)
                     (vector-set! st 2 (cons (cons key #t) enq))))))
              ((eq? cn 'DeQue)
               (if (fx< (length args) 2)
                 (violate! 'tque-malformed-arity (list 'DeQue (length args)))
                 (let ((key (list (%arg->sym (list-ref args 0)) (%arg->sym (list-ref args 1)))))
                   (if (not (assoc key enq))
                     (violate! 'tque-unmatched-deque key)
                     (vector-set! st 2 (filter (lambda (p) (not (equal? (car p) key))) enq))))))
              ((eq? cn 'CrossCoreSetFlag)
               (if (not (fx= (length args) 2))
                 (violate! 'cross-core-flag-malformed-arity (list 'CrossCoreSetFlag (length args)))
                 (let ((md (%arg->int (list-ref args 0)))
                       (id (%arg->int (list-ref args 1))))
                   (if (not (and md id (fx>= md 0) (fx>= id 0) (fx<= id 15)))
                     (violate! 'cross-core-flag-invalid-id (list md id))
                     (case core-role
                       ((aic)  (set! aic-sets  (cons id aic-sets)))
                       ((aiv)  (set! aiv-sets  (cons id aiv-sets)))
                       ((aiv0) (set! aiv0-sets (cons id aiv0-sets)))
                       ((aiv1) (set! aiv1-sets (cons id aiv1-sets)))
                       (else   (set! any-sets  (cons id any-sets))))))))
              ((eq? cn 'CrossCoreWaitFlag)
               (if (not (fx= (length args) 2))
                 (violate! 'cross-core-flag-malformed-arity (list 'CrossCoreWaitFlag (length args)))
                 (let ((md (%arg->int (list-ref args 0)))
                       (id (%arg->int (list-ref args 1))))
                   (if (not (and md id (fx>= md 0) (fx>= id 0) (fx<= id 15)))
                     (violate! 'cross-core-flag-invalid-id (list md id))
                     (case core-role
                       ((aic)  (set! aic-waits  (cons id aic-waits)))
                       ((aiv)  (set! aiv-waits  (cons id aiv-waits)))
                       ((aiv0) (set! aiv0-waits (cons id aiv0-waits)))
                       ((aiv1) (set! aiv1-waits (cons id aiv1-waits)))
                       (else   (set! any-waits  (cons id any-waits)))))))))))
        (def (clone-state st)
          (vector (%alist-copy (vector-ref st 0))
                  (%alist-copy (vector-ref st 1))
                  (%alist-copy (vector-ref st 2))))
        (def (walk-stmts stmts st core-role)
          (for-each
            (lambda (s)
              (cond
                ((c-node-of? s 'Block)
                 (walk-stmts (c-node-children s) st core-role))
                ((c-node-of? s 'ExprStmt)
                 (let ((e0 (%first-child-of-field (c-node-children s) 'expr)))
                   (when (c-node-of? e0 'CallExpr)
                     (handle-call! e0 st core-role))))
                ((c-node-of? s 'IfStmt)
                 (let* ((cs    (c-node-children s))
                        (cf    (c-find-field cs 'cond))
                        (tf    (c-find-field cs 'then-body))
                        (ef    (c-find-field cs 'else-body))
                        (sub0? (and (eq? core-role 'aiv) (%cond-has-subblock-zero? cf)))
                        (trole (if sub0? 'aiv0 (or (%cond-core-role cf) core-role)))
                        (erole (if sub0? 'aiv1 core-role))
                        (st-t  (clone-state st))
                        (st-e  (clone-state st)))
                   (when tf (walk-stmts (c-field-children tf) st-t trole))
                   (when ef (walk-stmts (c-field-children ef) st-e erole))
                   ;; Both branches must converge to identical linear flag/queue state.
                   (unless (%alist-equal? (vector-ref st-t 0) (vector-ref st-e 0))
                     (violate! 'pipe-branch-flag-imbalance
                               (%state-diff-keys (vector-ref st-t 0) (vector-ref st-e 0))))
                   (unless (%alist-equal? (vector-ref st-t 1) (vector-ref st-e 1))
                     (violate! 'tque-branch-alloc-imbalance
                               (%state-diff-keys (vector-ref st-t 1) (vector-ref st-e 1))))
                   (unless (%alist-equal? (vector-ref st-t 2) (vector-ref st-e 2))
                     (violate! 'tque-branch-enque-imbalance
                               (%state-diff-keys (vector-ref st-t 2) (vector-ref st-e 2))))
                   (vector-set! st 0 (vector-ref st-t 0))
                   (vector-set! st 1 (vector-ref st-t 1))
                   (vector-set! st 2 (vector-ref st-t 2))))
                ((or (c-node-of? s 'ForStmt) (c-node-of? s 'WhileStmt))
                 (let* ((bf    (c-find-field (c-node-children s) 'body))
                        (entry (clone-state st)))
                   (when bf (walk-stmts (c-field-children bf) st core-role))
                   ;; Loop body must preserve exact linear conservation across iterations.
                   (unless (%alist-equal? (vector-ref st 0) (vector-ref entry 0))
                     (violate! 'pipe-loop-flag-leak
                               (%state-diff-keys (vector-ref st 0) (vector-ref entry 0))))
                   (unless (%alist-equal? (vector-ref st 1) (vector-ref entry 1))
                     (violate! 'tque-loop-alloc-leak
                               (%state-diff-keys (vector-ref st 1) (vector-ref entry 1))))
                   (unless (%alist-equal? (vector-ref st 2) (vector-ref entry 2))
                     (violate! 'tque-loop-enque-leak
                               (%state-diff-keys (vector-ref st 2) (vector-ref entry 2))))))))
            stmts))
        (let ((bf (c-find-field (c-node-children kdecl) 'body))
              (st (vector '() '() '())))
          (when bf (walk-stmts (c-field-children bf) st #f))
          ;; Exit conservation: zero dangling flags, allocated tensors, or enqueued items.
          (for-each (lambda (p) (violate! 'pipe-dangling-set-flag (car p))) (vector-ref st 0))
          (for-each (lambda (p) (violate! 'tque-leaked-tensor (car p))) (vector-ref st 1))
          (for-each (lambda (p) (violate! 'tque-dangling-enque (car p))) (vector-ref st 2))
          ;; Cross-core AIC <-> AIV exact per-flag-ID count conservation:
          ;; every CrossCoreSetFlag(id) emitted by one core role must be matched
          ;; 1:1 by the exact same count of CrossCoreWaitFlag(id) on the peer role.
          (let* ((count-ids
                   (lambda (ids)
                     (let ((ht (make-hash-table-eq)))
                       (for-each (lambda (id) (hash-put! ht id (fx+ (hash-ref ht id 0) 1))) ids)
                       ht)))
                 (check-xcore
                   (lambda (sets waits tag-set tag-wait)
                     (let ((sc (count-ids sets))
                           (wc (count-ids waits)))
                       (hash-for-each
                         (lambda (id nset)
                           (let ((nwait (hash-ref wc id 0)))
                             (when (fx> nset nwait)
                               (violate! tag-set (list id nset nwait)))))
                         sc)
                       (hash-for-each
                         (lambda (id nwait)
                           (let ((nset (hash-ref sc id 0)))
                             (when (fx> nwait nset)
                               (violate! tag-wait (list id nset nwait)))))
                         wc)))))
            ;; Prevent ambiguous flag-ID aliasing between physical AIV0 and AIV1 sub-cores.
            (for-each (lambda (id)
                        (when (memv id aiv1-sets)
                          (violate! 'cross-core-subcore-flag-collision (list 'set id))))
                      aiv0-sets)
            (for-each (lambda (id)
                        (when (memv id aiv1-waits)
                          (violate! 'cross-core-subcore-flag-collision (list 'wait id))))
                      aiv0-waits)
            (let ((all-aiv-sets  (append aiv-sets  aiv0-sets  aiv1-sets))
                  (all-aiv-waits (append aiv-waits aiv0-waits aiv1-waits)))
              (check-xcore aic-sets all-aiv-waits 'cross-core-aic-set-unwaited-by-aiv 'cross-core-aiv-wait-unset-by-aic)
              (check-xcore all-aiv-sets aic-waits 'cross-core-aiv-set-unwaited-by-aic 'cross-core-aic-wait-unset-by-aiv)
              (check-xcore any-sets any-waits 'cross-core-unscoped-set-unmatched 'cross-core-unscoped-wait-unmatched))))))
    (if (c-node-of? unit 'TranslationUnit)
      (for-each (lambda (it)
                  (when (or (c-node-of? it 'KernelDecl) (c-node-of? it 'InlineFnDecl))
                    (audit-kernel it)))
                (c-node-children unit))
      (when (or (c-node-of? unit 'KernelDecl) (c-node-of? unit 'InlineFnDecl))
        (audit-kernel unit)))
    (using (vs (reverse violations) :- :list) vs)))

(def (c-tree-audit-npu-pipe-deadlock-free?
       (unit : c-node)
       forbid-pipe-all?: (forbid-pipe-all? : :boolean := #t))
  => :boolean
  (null? (c-tree-audit-npu-pipe-deadlock-report unit forbid-pipe-all?: forbid-pipe-all?)))

;; ---------------------------------------------------------------------------
;; 3. Structural Bare-CCE / CANN 9.2 Hardware Hygiene Gate (CST-level)
;; ---------------------------------------------------------------------------

(def (%c-node-text-contains? node (needle : :string)) => :boolean
  (let ((nlen (string-length needle)))
    (def (str-has? s)
      (let ((slen (string-length s)))
        (let lp ((i 0))
          (cond
            ((fx> (fx+ i nlen) slen) #f)
            ((string=? (substring s i (fx+ i nlen)) needle) #t)
            (else (lp (fx+ i 1)))))))
    (cond
      ((c-tok? node) (str-has? (c-tok-lexeme node)))
      ((c-field? node)
       (let lp ((xs (c-field-children node)))
         (and (pair? xs) (or (%c-node-text-contains? (car xs) needle) (lp (cdr xs))))))
      ((c-node? node)
       (let lp ((xs (c-node-children node)))
         (and (pair? xs) (or (%c-node-text-contains? (car xs) needle) (lp (cdr xs))))))
      (else #f))))

(def (%hygiene-parse-uint-lit (s : :string))
  (let ((n (string-length s)))
    (if (fx= n 0)
      #f
      (let lp-end ((end n))
        (if (and (fx> end 0)
                 (let ((ch (string-ref s (fx- end 1))))
                   (or (char=? ch #\u) (char=? ch #\U) (char=? ch #\l) (char=? ch #\L))))
          (lp-end (fx- end 1))
          (if (fx= end 0)
            #f
            (%npu-parse-int-strict (substring s 0 end))))))))

(def (%hygiene-unwrap-uint n)
  (cond
    ((c-node-of? n 'NumberExpr)
     (let ((lx (c-field-first-lex (c-find-field (c-node-children n) 'value))))
       (and lx (%hygiene-parse-uint-lit lx))))
    ((c-node-of? n 'GroupedExpr)
     (let ((x (%first-child-of-field (c-node-children n) 'expr))) (and x (%hygiene-unwrap-uint x))))
    ((c-node-of? n 'CastExpr)
     (let ((x (%first-child-of-field (c-node-children n) 'operand))) (and x (%hygiene-unwrap-uint x))))
    (else #f)))

(def (%is-copy-ubuf-to-gm-sym? cn) => :boolean
  (and (symbol? cn)
       (let ((s (symbol->string cn)))
         (and (fx>= (string-length s) 15)
              (string=? (substring s 0 15) "copy_ubuf_to_gm")))))

(def (%vec-repeat-arg-index cn)
  (cond
    ((memq cn '(vexp vrec vconv_f162f32 vconv_f322f16r vconv_bf162f32 vconv_f322bf16r
                vconv_f322s32r vconv_s322f32 vcgadd vcgmax)) 2)
    ((memq cn '(vadd vsub vmul vdiv vmax vmuls vadds vmaxs vmins vector_dup vshl)) 3)
    (else #f)))

(def (%mask-arg-all-ones? node) => :boolean
  (cond
    ((c-node-of? node 'GroupedExpr)
     (let ((x (%first-child-of-field (c-node-children node) 'expr)))
       (and x (%mask-arg-all-ones? x))))
    ((c-node-of? node 'UnaryExpr)
     (let ((op (c-field-first-lex (c-find-field (c-node-children node) 'operator)))
           (x  (%first-child-of-field (c-node-children node) 'operand)))
       (and op (string=? op "~") x
            (let ((iv (%hygiene-unwrap-uint x))) (and iv (fx= iv 0))))))
    ((c-node-of? node 'NumberExpr)
     (let ((lx (c-field-first-lex (c-find-field (c-node-children node) 'value))))
       (and lx (or (string=? lx "0xffffffffffffffffULL")
                   (string=? lx "0xFFFFFFFFFFFFFFFFULL")))))
    (else #f)))

(def (c-tree-audit-npu-hygiene-report (unit : c-node)) => :list
  (let ((violations '()))
    (def (violate! kind detail)
      (set! violations (cons (cons kind detail) violations)))
    (def (audit-kernel kdecl)
      (let ((has-vnchwconv?       #f)
            (has-pipe-v-to-s?     #f)
            (has-copy-ub-to-gm?   #f)
            (has-pipe-mte3-sync?  #f)
            (mask-narrowed?       #f)
            (va0-dirty?           #f)
            (va4-dirty?           #f))
        (def (walk n)
          (cond
            ((c-field? n) (for-each walk (c-field-children n)))
            ((c-node? n)
             (let ((k (c-node-kind n))
                   (cs (c-node-children n)))
               (cond
                 ((eq? k 'CallExpr)
                  (let ((cn (%call-callee n))
                        (args (%call-args n)))
                    (cond
                      ((memq cn '(aclrtSynchronizeStream aclrtMemcpy aclrtMemcpyAsync))
                       (violate! 'npu-host-api-in-device-kernel cn))
                      ((eq? cn 'pipe_barrier)
                       (let ((a0 (and (pair? args) (%arg->sym (car args)))))
                         (when (or (not a0) (eq? a0 'PIPE_ALL))
                           (violate! 'npu-pipe-all-serialization-hazard (or a0 'PIPE_ALL)))))
                      ((memq cn '(CrossCoreSetFlag CrossCoreWaitFlag))
                       (let ((id (and (fx>= (length args) 2) (%arg->int (list-ref args 1)))))
                         (when (and id (fx= id 9))
                           (violate! 'npu-reserved-barrier-flag-9 (list cn id)))))
                      ((memq cn '(SetFlag WaitFlag set_flag wait_flag))
                       (when (fx>= (length args) 2)
                         (let ((sp (%arg->sym (list-ref args 0)))
                               (dp (%arg->sym (list-ref args 1)))
                               (ev (and (fx>= (length args) 3) (%arg->int (list-ref args 2)))))
                           (when (and (eq? sp 'PIPE_V) (eq? dp 'PIPE_S))
                             (set! has-pipe-v-to-s? #t)
                             (when (memq cn '(WaitFlag wait_flag))
                               (cond ((and ev (or (fx= ev 0) (fx= ev 4))) (set! va0-dirty? #f))
                                     ((and ev (or (fx= ev 1) (fx= ev 5))) (set! va4-dirty? #f))
                                     (else (set! va0-dirty? #f) (set! va4-dirty? #f)))))
                           (when (or (and (eq? sp 'PIPE_MTE3) (eq? dp 'PIPE_V))
                                     (and (eq? sp 'PIPE_V) (eq? dp 'PIPE_MTE3)))
                             (set! has-pipe-mte3-sync? #t)))))
                      ((eq? cn 'vnchwconv)
                       (set! has-vnchwconv? #t))
                      ((memq cn '(scatter_vnchwconv_b16 scatter_vnchwconv_b32))
                       (set! has-vnchwconv? #t)
                       (let ((va (and (pair? args) (%arg->sym (car args)))))
                         (cond
                           ((eq? va 'VA0)
                            (when va0-dirty? (violate! 'npu-va-register-burst-race (list cn va)))
                            (set! va0-dirty? #t))
                           ((eq? va 'VA4)
                            (when va4-dirty? (violate! 'npu-va-register-burst-race (list cn va)))
                            (set! va4-dirty? #t)))))
                      ((eq? cn 'set_vector_mask)
                       (when (fx>= (length args) 2)
                         (let ((hi-zero? (let ((iv (%hygiene-unwrap-uint (list-ref args 0)))) (and iv (fx= iv 0))))
                               (hi-full? (%mask-arg-all-ones? (list-ref args 0)))
                               (lo-full? (%mask-arg-all-ones? (list-ref args 1))))
                           (set! mask-narrowed? (not (and lo-full? (or hi-zero? hi-full?)))))))
                      ((memq cn '(copy_gm_to_ubuf_align_b16 copy_gm_to_ubuf_align_b32
                                  copy_ubuf_to_gm_align_b16 copy_ubuf_to_gm_align_b32))
                       (when (%is-copy-ubuf-to-gm-sym? cn)
                         (set! has-copy-ub-to-gm? #t)
                         (when (and (fx>= (length args) 2) (%c-node-text-contains? (list-ref args 1) "__gm__"))
                           (violate! 'npu-dma-ubuf-to-gm-wrong-as-cast cn)))
                       (let ((nr (and (fx>= (length args) 4) (%hygiene-unwrap-uint (list-ref args 3))))
                             (lb (and (fx>= (length args) 5) (%hygiene-unwrap-uint (list-ref args 4))))
                             (rp (and (fx>= (length args) 7) (%hygiene-unwrap-uint (list-ref args 6)))))
                         (when (or (and nr (or (fx<= nr 0) (fx> nr 4095)))
                                   (and lb (or (fx<= lb 0) (fx> lb 32768)))
                                   (and rp (or (fx< rp 0) (fx> rp 31))))
                           (violate! 'npu-dma-bounds-exceeded (list cn nr lb rp)))))
                      ((eq? cn 'kont_ascend_datacopy_aligned)
                       (let ((lb (and (fx>= (length args) 5) (%hygiene-unwrap-uint (list-ref args 4)))))
                         (when (and lb (or (fx<= lb 0) (fx> lb 32768)))
                           (violate! 'npu-dma-bounds-exceeded (list cn lb)))))
                      ((%is-copy-ubuf-to-gm-sym? cn)
                       (set! has-copy-ub-to-gm? #t)
                       (when (and (fx>= (length args) 2)
                                  (%c-node-text-contains? (list-ref args 1) "__gm__"))
                         (violate! 'npu-dma-ubuf-to-gm-wrong-as-cast cn)))
                      (else
                       (let ((ri (%vec-repeat-arg-index cn)))
                         (when (and ri (fx> (length args) ri))
                           (let ((rv (%hygiene-unwrap-uint (list-ref args ri))))
                             (when (and rv (or (fx<= rv 0) (fx> rv 240)))
                               (violate! 'npu-repeat-counter-wraparound (list cn rv))))))))))
                 ((eq? k 'CastExpr)
                  (let ((tf (c-find-field cs 'type))
                        (op (%first-child-of-field cs 'operand)))
                    (when (and tf op
                               (%c-node-text-contains? tf "__ubuf__")
                               (let ((iv (%hygiene-unwrap-uint op)))
                                 (and iv (fx>= iv 0) (fx< iv 512))))
                      (violate! 'npu-ub-zero-base-pointer-hazard 'ub-base-lt-512))))
                 ((eq? k 'VarDeclInit)
                  (let* ((nf (c-find-field cs 'name))
                         (nm (and nf (c-field-first-lex nf)))
                         (iv (%hygiene-unwrap-uint (%first-child-of-field cs 'init))))
                    (when (and nm (string=? nm "half"))
                      (violate! 'npu-half-type-shadowing 'half))
                    (when (and nm (string=? nm "blkStride") iv (fx= iv 8))
                      (violate! 'npu-ub-8way-bank-conflict 'blkStride=8))))
                 ((eq? k 'AssignExpr)
                  (let ((lhs (%arg->sym (%first-child-of-field cs 'left)))
                        (rhs (%hygiene-unwrap-uint (%first-child-of-field cs 'right))))
                    (when (and (eq? lhs 'blkStride) rhs (fx= rhs 8))
                      (violate! 'npu-ub-8way-bank-conflict 'blkStride=8)))))
               (for-each walk cs)))))
        (let ((bf (c-find-field (c-node-children kdecl) 'body)))
          (when bf (walk bf))
          (when (and has-vnchwconv? (not has-pipe-v-to-s?))
            (violate! 'npu-vnchwconv-missing-pipe-v-to-s-sync 'vnchwconv))
          (when (and has-copy-ub-to-gm? (not has-pipe-mte3-sync?))
            (violate! 'npu-copy-ubuf-to-gm-missing-pipe-sync 'copy_ubuf_to_gm))
          (when mask-narrowed?
            (violate! 'npu-tail-mask-leak 'set_vector_mask-unrestored)))))
    (if (c-node-of? unit 'TranslationUnit)
      (for-each (lambda (it)
                  (when (or (c-node-of? it 'KernelDecl) (c-node-of? it 'InlineFnDecl))
                    (audit-kernel it)))
                (c-node-children unit))
      (when (or (c-node-of? unit 'KernelDecl) (c-node-of? unit 'InlineFnDecl))
        (audit-kernel unit)))
    (using (vs (reverse violations) :- :list) vs)))

(def (c-tree-audit-npu-hygiene-clean? (unit : c-node)) => :boolean
  (null? (c-tree-audit-npu-hygiene-report unit)))
