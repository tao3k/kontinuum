;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core-Role-Aware CST Event-DAG Extractor & Dual-Stream Discrete-Event
;;; NPU Pipeline Simulator (`kernel/s-tile-lang/pipe-dag.ss`).
;;;
;;; Mechanically paired with:
;;;   - `dev/proofs/lean/STileLangNpuPipeSafety.lean` (Theorem 6b)
;;;   - `dev/proofs/lean/STileLangNpuDoubleBufferLaw.lean` (Theorems 9-13)
;;;
;;; Walks compiled S-Tile-Lang `c-node` CSTs, tags operations and flags with
;;; their core role (`'aic` inside `ASCEND_IS_AIC`, `'aiv` inside `ASCEND_IS_AIV`,
;;; or `'unified`), and runs a deterministic dual-stream discrete-event simulation
;;; with per-flag-ID FIFO cross-core queues (`AIC -> AIV` RAW + `AIV -> AIC` WAR)
;;; and physically separated AIC/AIV hardware tracks on `1 AIC : 2 AIV` SKUs.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .o .@ .has?)
        :tao3k/kontinuum/compiler/abi/c/tree
        "npu-physics.ss")

(export
  extract-c-tree-npu-event-dag
  simulate-extracted-cst-dag)

(declare (block) (standard-bindings) (extended-bindings))

(def (%round-3 (v : :flonum)) => :flonum
  (:- (fl/ (flround (fl* v 1000.0)) 1000.0) :flonum))

(def (%cst-first-child cs fname)
  (let ((f (c-find-field cs fname)))
    (and f (pair? (c-field-children f)) (car (c-field-children f)))))

(def (%cst-callee node)
  (and (c-node-of? node 'CallExpr)
       (let ((c0 (%cst-first-child (c-node-children node) 'callee)))
         (cond ((c-node-of? c0 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children c0) 'name)))
               ((c-tok? c0) (string->symbol (c-tok-lexeme c0)))
               (else #f)))))

(def (%cst-args node)
  (if (c-node-of? node 'CallExpr)
    (let lp ((cs (c-node-children node)) (acc '()))
      (cond ((null? cs) (reverse acc))
            ((and (c-field-of? (car cs) 'argument) (pair? (c-field-children (car cs))))
             (lp (cdr cs) (cons (car (c-field-children (car cs))) acc)))
            (else (lp (cdr cs) acc))))
    '()))

(def (%cst-arg-sym n)
  (cond ((c-node-of? n 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children n) 'name)))
        ((c-node-of? n 'GroupedExpr)
         (let ((x (%cst-first-child (c-node-children n) 'expr))) (and x (%cst-arg-sym x))))
        ((c-tok? n) (string->symbol (c-tok-lexeme n)))
        (else #f)))

(def (%cst-parse-uint s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((cp (char->integer (string-ref s i))))
          (if (and (fx>= cp 48) (fx<= cp 57))
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
            acc))))))

(def (%cst-arg-int n default)
  (cond ((c-node-of? n 'NumberExpr)
         (let ((lx (c-field-first-lex (c-find-field (c-node-children n) 'value))))
           (if lx (%cst-parse-uint lx) default)))
        ((c-node-of? n 'GroupedExpr)
         (let ((x (%cst-first-child (c-node-children n) 'expr))) (if x (%cst-arg-int x default) default)))
        (else default)))

(def (%cond-core-role cf)
  (and cf
       (let ((role #f))
         (def (scan x)
           (cond
             ((c-tok? x)
              (let ((lx (c-tok-lexeme x)))
                (cond ((string=? lx "ASCEND_IS_AIC") (set! role 'aic))
                      ((string=? lx "ASCEND_IS_AIV") (set! role 'aiv)))))
             ((c-node? x)  (for-each scan (c-node-children x)))
             ((c-field? x) (for-each scan (c-field-children x)))))
         (scan cf)
         role)))

(def (%pipe-sym->track s)
  (case s
    ((PIPE_MTE2) 'MTE2)
    ((PIPE_MTE1) 'MTE1)
    ((PIPE_M)    'Cube)
    ((PIPE_V)    'Vector)
    ((PIPE_MTE3 PIPE_FIX) 'MTE3)
    (else #f)))

(def (%sym-has-prefix? sym (pfx : :string)) => :boolean
  (if (not (symbol? sym))
    #f
    (let ((s (symbol->string sym)) (n (string-length pfx)))
      (and (fx>= (string-length s) n) (string=? (substring s 0 n) pfx)))))

(def (%cst-vec-op? callee) => :boolean
  (if (memq callee '(Add Sub Mul Div Exp Silu ReduceMax ReduceSum ShiftRight BitwiseAnd Cast
                     kont_npu_vec_add kont_npu_vec_mul kont_npu_vec_exp kont_npu_vec_silu
                     kont_npu_vec_reduce_max kont_npu_vec_reduce_sum))
    #t #f))

(def (%tag-ev base role)
  (if (eq? role 'unified) base (append base (list role))))

;; Walk a compiled `c-node` CST and extract an ordered list of NPU hardware DAG events.
;; Events inside `ASCEND_IS_AIC` / `ASCEND_IS_AIV` carry a trailing `'aic` or `'aiv`
;; role tag while keeping backward-compatible `(car/cadr/caddr)` positions.
(def (extract-c-tree-npu-event-dag (unit : c-node)) => :list
  (let ((acc '()))
    (def (emit! ev) (set! acc (cons ev acc)))
    (def (walk x role)
      (cond
        ((c-node-of? x 'IfStmt)
         (let* ((cs   (c-node-children x))
                (cf   (c-find-field cs 'cond))
                (tf   (c-find-field cs 'then-body))
                (ef   (c-find-field cs 'else-body))
                (trol (or (%cond-core-role cf) role)))
           (when tf (for-each (lambda (ch) (walk ch trol)) (c-field-children tf)))
           (when ef (for-each (lambda (ch) (walk ch role)) (c-field-children ef)))))
        ((c-node-of? x 'CallExpr)
         (let ((callee (%cst-callee x))
               (args   (%cst-args x)))
           (cond
             ((and (eq? callee 'SetFlag) (fx>= (length args) 3))
              (let ((st (%pipe-sym->track (%cst-arg-sym (car args))))
                    (dt (%pipe-sym->track (%cst-arg-sym (cadr args))))
                    (ev (%cst-arg-int (caddr args) 0)))
                (when (and st dt) (emit! (%tag-ev (list 'set-flag st dt ev) role)))))
             ((and (eq? callee 'WaitFlag) (fx>= (length args) 3))
              (let ((st (%pipe-sym->track (%cst-arg-sym (car args))))
                    (dt (%pipe-sym->track (%cst-arg-sym (cadr args))))
                    (ev (%cst-arg-int (caddr args) 0)))
                (when (and st dt) (emit! (%tag-ev (list 'wait-flag st dt ev) role)))))
             ((and (eq? callee 'CrossCoreSetFlag) (fx>= (length args) 2))
              (emit! (%tag-ev (list 'cross-set (%cst-arg-int (cadr args) 0)) role)))
             ((and (eq? callee 'CrossCoreWaitFlag) (fx>= (length args) 2))
              (emit! (%tag-ev (list 'cross-wait (%cst-arg-int (cadr args) 0)) role)))
             ((and (eq? callee 'pipe_barrier) (pair? args) (eq? (%cst-arg-sym (car args)) 'PIPE_ALL))
              (emit! (%tag-ev '(pipe-all) role)))
             ((and (memq callee '(DataCopyPad DataCopy)) (fx>= (length args) 3))
              (let* ((src-s (%cst-arg-sym (cadr args)))
                     (bytes (fxmax 32 (%cst-arg-int (caddr args) 4096)))
                     (trk   (if (%sym-has-prefix? src-s "ub_") 'MTE3 'MTE2)))
                (emit! (%tag-ev (list 'op trk bytes) role))))
             ((and (eq? callee 'LoadData2D) (fx>= (length args) 3))
              (emit! (%tag-ev (list 'op 'MTE1 (fxmax 32 (%cst-arg-int (caddr args) 4096))) role)))
             ((and (eq? callee 'Mmad) (fx>= (length args) 6))
              (let ((m (fxmax 16 (%cst-arg-int (list-ref args 3) 64)))
                    (k (fxmax 16 (%cst-arg-int (list-ref args 4) 64)))
                    (n (fxmax 16 (%cst-arg-int (list-ref args 5) 64))))
                (emit! (%tag-ev (list 'op 'Cube (fx* 2 (fx* m (fx* k n)))) role))))
             ((and (eq? callee 'Fixpipe) (fx>= (length args) 3))
              (emit! (%tag-ev (list 'op 'MTE3 (fxmax 32 (%cst-arg-int (caddr args) 4096))) role)))
             ((%cst-vec-op? callee)
              (let ((cnt (if (fx>= (length args) 3) (fxmax 16 (%cst-arg-int (caddr args) 1024)) 1024)))
                (emit! (%tag-ev (list 'op 'Vector cnt) role)))))
           (for-each (lambda (ch) (walk ch role)) (c-node-children x))))
        ((c-node? x)  (for-each (lambda (ch) (walk ch role)) (c-node-children x)))
        ((c-field? x) (for-each (lambda (ch) (walk ch role)) (c-field-children x)))))
    (walk unit 'unified)
    (reverse acc)))

(def (%ev-role item)
  (let ((tag (car item)))
    (case tag
      ((op)                   (if (fx>= (length item) 4) (list-ref item 3) 'unified))
      ((set-flag wait-flag)   (if (fx>= (length item) 5) (list-ref item 4) 'unified))
      ((cross-set cross-wait) (if (fx>= (length item) 3) (list-ref item 2) 'unified))
      ((pipe-all)             (if (fx>= (length item) 2) (list-ref item 1) 'unified))
      (else 'unified))))

;; Physical track mapping: on disaggregated 1 AIC : 2 AIV SKUs (`ratio >= 2`),
;; AIV executes on independent hardware engines (`AIV_MTE2`, `AIV_Vector`, `AIV_MTE3`)
;; concurrent with AIC (`AIC_MTE2`, `AIC_MTE1`, `AIC_Cube`, `AIC_MTE3`).
;; On `1:1` unified SKUs, AIC and AIV share the single core's `MTE2`/`MTE3` tracks.
(def (%phys-track trk role separate-cores?)
  (if (not separate-cores?)
    trk
    (case role
      ((aic) (case trk
               ((MTE2)   'AIC_MTE2)
               ((MTE1)   'AIC_MTE1)
               ((Cube)   'AIC_Cube)
               ((Vector) 'AIC_Vector)
               ((MTE3)   'AIC_MTE3)
               (else     trk)))
      ((aiv) (case trk
               ((MTE2)   'AIV_MTE2)
               ((MTE1)   'AIV_MTE1)
               ((Cube)   'AIV_Cube)
               ((Vector) 'AIV_Vector)
               ((MTE3)   'AIV_MTE3)
               (else     trk)))
      (else trk))))

(def (%fifo-push! ht key val)
  (hash-put! ht key (append (hash-ref ht key '()) (list val))))

(def (%fifo-nonempty? ht key)
  (pair? (hash-ref ht key '())))

(def (%fifo-pop! ht key)
  (let ((q (hash-ref ht key '())))
    (if (pair? q)
      (begin (hash-put! ht key (cdr q)) (car q))
      0.0)))

(def (simulate-extracted-cst-dag dag physics (db : :fixnum) (hw-alist : :list))
  (let* ((prof-id   (if (.has? physics profile-id) (.@ physics profile-id) 'ascend-910b))
         (hbm-bw    (flmax 10.0  (exact->inexact (.@ physics hbm-bw-gbps))))
         (l1-bw     (flmax 50.0  (exact->inexact (.@ physics l1-bw-gbps))))
         (ub-bw     (flmax 50.0  (exact->inexact (.@ physics ub-bw-gbps))))
         (cube-tf   (flmax 1.0   (exact->inexact (.@ physics cube-tflops))))
         (vec-tf    (flmax 0.5   (exact->inexact (.@ physics vec-tflops))))
         (aiv-ratio (fxmax 1 (.@ physics aic-to-aiv-ratio)))
         (aiv-cnt   (exact->inexact aiv-ratio))
         (has-aic?  (let lp ((xs dag)) (and (pair? xs) (or (eq? (%ev-role (car xs)) 'aic) (lp (cdr xs))))))
         (has-aiv?  (let lp ((xs dag)) (and (pair? xs) (or (eq? (%ev-role (car xs)) 'aiv) (lp (cdr xs))))))
         (dual?     (and has-aic? has-aiv?))
         (sep-hw?   (and dual? (fx>= aiv-ratio 2)))
         (dag-xc?   (let lp ((xs dag)) (and (pair? xs) (or (memq (caar xs) '(cross-set cross-wait)) (lp (cdr xs))))))
         (aiv-eff   (if (and dag-xc? (fx>= aiv-ratio 2)) aiv-cnt 1.0))
         (flag-us   (exact->inexact (.@ physics flag-sync-us)))
         (xc-us     (exact->inexact (.@ physics cross-core-sync-us)))
         (pall-us   (exact->inexact (.@ physics pipe-all-drain-us)))
         (all-trks  (if sep-hw?
                      '(AIC_MTE2 AIC_MTE1 AIC_Cube AIC_Vector AIC_MTE3
                        AIV_MTE2 AIV_MTE1 AIV_Cube AIV_Vector AIV_MTE3
                        MTE2 MTE1 Cube Vector MTE3)
                      '(MTE2 MTE1 Cube Vector MTE3)))
         (free-t    (make-hash-table-eq))
         (wait-t    (make-hash-table-eq))
         (busy-t    (make-hash-table-eq))
         (flag-t    (make-hash-table))
         (xcore-q   (make-hash-table))
         (events    '())
         (bubble-sum 0.0)
         (has-pall? #f)
         (has-xc?   #f)
         (deadlock? #f)
         (seq-idx   0))
    (for-each (lambda (p)
                (hash-put! free-t p 0.0)
                (hash-put! wait-t p 0.0)
                (hash-put! busy-t p 0.0))
              all-trks)
    (def (op-dur trk mag)
      (case trk
        ((MTE2)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* hbm-bw 1000.0))))
        ((MTE1)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* l1-bw  1000.0))))
        ((Cube)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* cube-tf 1.0e6))))
        ((Vector) (flmax 0.005 (flmax (fl/ (fl* 6.0 (exact->inexact mag)) (fl* (fl* vec-tf aiv-eff) 1.0e6))
                                      (fl/ (fl* 4.0 (exact->inexact mag)) (fl* (fl* ub-bw aiv-eff) 1000.0)))))
        ((MTE3)   (flmax 0.005 (fl/ (exact->inexact mag) (fl* hbm-bw 1000.0))))
        (else 0.005)))
    (def (max-trks trks)
      (let lp ((ps trks) (m 0.0))
        (if (null? ps) m (lp (cdr ps) (flmax m (hash-ref free-t (car ps) 0.0))))))
    (def (role-tracks role)
      (if sep-hw?
        (case role
          ((aic) '(AIC_MTE2 AIC_MTE1 AIC_Cube AIC_Vector AIC_MTE3))
          ((aiv) '(AIV_MTE2 AIV_MTE1 AIV_Cube AIV_Vector AIV_MTE3))
          (else  '(MTE2 MTE1 Cube Vector MTE3)))
        '(MTE2 MTE1 Cube Vector MTE3)))
    (def (xcore-key role action fid)
      (cond
        ((and (eq? role 'aic) (eq? action 'set))  (list 'aic->aiv fid))
        ((and (eq? role 'aiv) (eq? action 'wait)) (list 'aic->aiv fid))
        ((and (eq? role 'aiv) (eq? action 'set))  (list 'aiv->aic fid))
        ((and (eq? role 'aic) (eq? action 'wait)) (list 'aiv->aic fid))
        (else                                     (list 'any fid))))
    (def (exec-item! item)
      (let ((role (%ev-role item)))
        (case (car item)
          ((op)
           (let* ((ctrk (cadr item))
                  (mag  (caddr item))
                  (ptrk (%phys-track ctrk role sep-hw?))
                  (pf   (hash-ref free-t ptrk 0.0))
                  (dr   (hash-ref wait-t ptrk 0.0))
                  (st   (flmax pf dr))
                  (dur  (op-dur ctrk mag))
                  (en   (fl+ st dur))
                  (bub  (flmax 0.0 (fl- st pf))))
             (hash-put! free-t ptrk en)
             (hash-put! busy-t ctrk (fl+ (hash-ref busy-t ctrk 0.0) dur))
             (set! bubble-sum (fl+ bubble-sum bub))
             (set! events (cons (.o iter: seq-idx slot: (fxmodulo seq-idx db) pipe: ctrk
                                    start-us: (%round-3 st)
                                    end-us:   (%round-3 en)
                                    wait-bubble-us: (%round-3 bub))
                                events))
             (set! seq-idx (fx+ seq-idx 1))))
          ((set-flag)
           (let* ((st   (cadr item)) (dt (caddr item)) (ev (cadddr item))
                  (pst  (%phys-track st role sep-hw?))
                  (k    (list role st dt ev))
                  (t    (fl+ (hash-ref free-t pst 0.0) flag-us)))
             (hash-put! flag-t k t)))
          ((wait-flag)
           (let* ((st   (cadr item)) (dt (caddr item)) (ev (cadddr item))
                  (pdt  (%phys-track dt role sep-hw?))
                  (k    (list role st dt ev))
                  (t    (hash-ref flag-t k 0.0)))
             (hash-put! wait-t pdt (flmax (hash-ref wait-t pdt 0.0) t))))
          ((cross-set)
           (set! has-xc? #t)
           (let* ((fid  (cadr item))
                  (k    (xcore-key role 'set fid))
                  (src-t (case role
                           ((aic) (flmax (hash-ref free-t (%phys-track 'Cube 'aic sep-hw?) 0.0)
                                         (hash-ref free-t (%phys-track 'MTE3 'aic sep-hw?) 0.0)))
                           ((aiv) (hash-ref free-t (%phys-track 'MTE2 'aiv sep-hw?) 0.0))
                           (else  (flmax (hash-ref free-t 'Cube 0.0) (hash-ref free-t 'MTE3 0.0)))))
                  (t    (fl+ src-t xc-us)))
             (%fifo-push! xcore-q k t)))
          ((cross-wait)
           (set! has-xc? #t)
           (let* ((fid  (cadr item))
                  (k    (xcore-key role 'wait fid))
                  (t    (%fifo-pop! xcore-q k))
                  (dsts (cond
                          ((and sep-hw? (eq? role 'aic)) '(AIC_MTE3))
                          ((and sep-hw? (eq? role 'aiv)) (role-tracks 'aiv))
                          (else                          '(MTE2 MTE1 Cube Vector MTE3)))))
             (for-each (lambda (p) (hash-put! wait-t p (flmax (hash-ref wait-t p 0.0) t))) dsts)))
          ((pipe-all)
           (set! has-pall? #t)
           (let ((t (fl+ (max-trks (role-tracks role)) pall-us)))
             (for-each (lambda (p) (hash-put! wait-t p (flmax (hash-ref wait-t p 0.0) t)))
                       (role-tracks role)))))))
    (if dual?
      ;; Deterministic dual-stream discrete-event simulation for physically disaggregated AIC & AIV streams.
      (let* ((aic-s (filter (lambda (it) (not (eq? (%ev-role it) 'aiv))) dag))
             (aiv-s (filter (lambda (it) (eq? (%ev-role it) 'aiv)) dag))
             (ready?
               (lambda (stream)
                 (and (pair? stream)
                      (let ((it (car stream)))
                        (if (eq? (car it) 'cross-wait)
                          (%fifo-nonempty? xcore-q (xcore-key (%ev-role it) 'wait (cadr it)))
                          #t))))))
        (let lp ((qa aic-s) (qv aiv-s))
          (cond
            ((and (null? qa) (null? qv)) #t)
            ((and (not sep-hw?) (ready? qv)) (exec-item! (car qv)) (lp qa (cdr qv)))
            ((ready? qa) (exec-item! (car qa)) (lp (cdr qa) qv))
            ((ready? qv) (exec-item! (car qv)) (lp qa (cdr qv)))
            (else (set! deadlock? #t)))))
      (for-each exec-item! dag))
    (if deadlock?
      (.o admitted?: #f
          reason: 'npu-cross-core-runtime-deadlock
          profile-id: prof-id
          iterations: (fxmax 1 seq-idx)
          double-buffer: db
          sync-mode: 'aic-aiv-workspace-pingpong
          total-us: 0.0
          exposed-wait-bubble-us: 0.0
          overlap-efficiency-pct: 0.0
          aic-aiv-load-balance-ratio: 0.0
          pipe-utilizations: '((MTE2 . 0.0) (MTE1 . 0.0) (Cube . 0.0) (Vector . 0.0) (MTE3 . 0.0))
          sram-high-water-bytes: hw-alist
          sram-overflow-pools: '()
          timeline-events: '())
      (let* ((tot-u    (flmax 0.001 (max-trks all-trks)))
             (b-mte2   (hash-ref busy-t 'MTE2   0.0))
             (b-mte1   (hash-ref busy-t 'MTE1   0.0))
             (b-cube   (hash-ref busy-t 'Cube   0.0))
             (b-vec    (hash-ref busy-t 'Vector 0.0))
             (b-mte3   (hash-ref busy-t 'MTE3   0.0))
             (serial-u (fl+ b-mte2 (fl+ b-mte1 (fl+ b-cube (fl+ b-vec b-mte3)))))
             (ov-pct   (%round-3 (flmin 100.0 (flmax 0.0 (fl* 100.0 (fl/ (fl- serial-u tot-u)
                                                                         (flmax 0.001 serial-u)))))))
             (aic-busy (fl+ b-mte1 b-cube))
             (aiv-busy (fl+ b-vec  b-mte3))
             (bal-rat  (%round-3 (fl/ (flmin aic-busy aiv-busy) (flmax 0.001 (flmax aic-busy aiv-busy)))))
             (u-pct    (lambda (b) (%round-3 (flmin 100.0 (fl* 100.0 (fl/ b tot-u))))))
             (smode    (cond (has-pall? 'pipe-all-barrier)
                             (has-xc?   'aic-aiv-workspace-pingpong)
                             (else      'directed-pingpong))))
        (.o admitted?: #t
            reason: 'admitted
            profile-id: prof-id
            iterations: (fxmax 1 seq-idx)
            double-buffer: db
            sync-mode: smode
            total-us: (%round-3 tot-u)
            exposed-wait-bubble-us: (%round-3 bubble-sum)
            overlap-efficiency-pct: ov-pct
            aic-aiv-load-balance-ratio: bal-rat
            pipe-utilizations: (list (cons 'MTE2   (u-pct b-mte2))
                                     (cons 'MTE1   (u-pct b-mte1))
                                     (cons 'Cube   (u-pct b-cube))
                                     (cons 'Vector (u-pct b-vec))
                                     (cons 'MTE3   (u-pct b-mte3)))
            sram-high-water-bytes: hw-alist
            sram-overflow-pools: '()
            timeline-events: (reverse events))))))
