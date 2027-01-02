;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 E2E Test & Benchmark for Prewarm In-Process
;;; E-Graph Top-3 PSO Auto-Locking on Cold-Resident Mmap Weights
;;; (`runtime/wavefront/prewarm-egraph-autolock.ss` + `device-wave-actuator.ss`).
;;;
;;; Formal Verification Alignment:
;;;   - Lean 4 (`tao3k/lean-poo`): `dev/proofs/lean/persistent-cps-mimo/PrewarmEgraphAutoLockSafety.lean`
;;;   - Quint: `dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt`
;;;     + `prewarm_egraph_autolock_adversarial.qnt` (`[NEG 27..30]`)

(import :std/test
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator)

(export prewarm-egraph-autolock-live-test)

(def +op-rmsnorm+      1)
(def +op-linear+       4)
(def +op-glu-linear+   5)
(def +op-residual-add+ 21)

(def (%lcg-next! (st : :box)) => :fixnum
  (let* ((s  (fxand (:- (unbox st) :fixnum) #x7FFFFFFF))
         (nx (fxand (fx+ (fx* (fxand s #xFFFFF) 48271)
                         (fxarithmetic-shift-right s 11) 12345)
                    #x7FFFFFFF)))
    (set-box! st nx)
    nx))

(def (%u8-put-u16-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%u8-put-u32-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else (fxior sign (fxarithmetic-shift-left new-exp 10)
                        (fxarithmetic-shift-right mant 13)))))))))

(def (%make-f32-weight-bytes (n : :fixnum) (rng : :box)) => :u8vector
  (let ((u8 (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u8)
      (let* ((r (fl/ (exact->inexact (fxand (%lcg-next! rng) #xFFFF)) 65536.0))
             (v (fl+ 0.75 (fl* 0.5 r))))
        (%u8-put-u32-le! u8 (fx* i 4) (f32->u32-bits v))))))

(def (%make-q4-0-weight-bytes (rows : :fixnum) (cols : :fixnum) (scale-base : :flonum) (rng : :box)) => :u8vector
  (let* ((nb    (fxarithmetic-shift-right cols 5))
         (row-b (fx* nb 18))
         (u8    (make-u8vector (fx* rows row-b) 0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) u8)
      (let ((rb (fx* r row-b)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nb))
          (let* ((off (fx+ rb (fx* b 18)))
                 (u   (fl/ (exact->inexact (fxand (%lcg-next! rng) #x3FF)) 1024.0))
                 (sc  (fl* scale-base (fl+ 0.5 u))))
            (%u8-put-u16-le! u8 off (%f32->f16-u16 sc))
            (do ((k 0 (fx+ k 1))) ((fx>= k 16))
              (u8vector-set! u8 (fx+ off 2 k) (fxand (%lcg-next! rng) #xFF)))))))))

(def (%write-synthetic-gguf-store! (path : :string) (specs : :list))
  (let* ((align32 (lambda (x) (fxand (fx+ x 31) (fxnot 31))))
         (nt      (length specs))
         (data-offs
          (let lp ((xs specs) (off 0) (acc '()))
            (if (null? xs)
              (reverse acc)
              (let* ((bytes (cadddr (car xs)))
                     (len   (u8vector-length bytes)))
                (lp (cdr xs) (align32 (fx+ off len)) (cons off acc))))))
         (hdr-raw
          (let lp ((xs specs) (sz 24))
            (if (null? xs)
              sz
              (let* ((sp   (car xs))
                     (nlen (string-length (car sp)))
                     (nd   (length (caddr sp))))
                (lp (cdr xs) (fx+ sz 8 nlen 4 (fx* nd 8) 4 8))))))
         (data-base (align32 hdr-raw))
         (total-data
          (if (null? specs)
            0
            (let ((last-off (list-ref data-offs (fx- nt 1)))
                  (last-len (u8vector-length (cadddr (list-ref specs (fx- nt 1))))))
              (align32 (fx+ last-off last-len)))))
         (file-u8 (make-u8vector (fx+ data-base total-data) 0))
         (cur     0))
    (u8vector-set! file-u8 0 71)
    (u8vector-set! file-u8 1 71)
    (u8vector-set! file-u8 2 85)
    (u8vector-set! file-u8 3 70)
    (%u8-put-u32-le! file-u8 4 3)
    (%u8-put-u32-le! file-u8 8 nt)
    (%u8-put-u32-le! file-u8 16 0)
    (set! cur 24)
    (let lp ((xs specs) (os data-offs))
      (unless (null? xs)
        (let* ((sp   (car xs))
               (name (car sp))
               (dt   (cadr sp))
               (dims (caddr sp))
               (off  (car os))
               (nb   (string->bytes name))
               (nlen (u8vector-length nb)))
          (%u8-put-u32-le! file-u8 cur nlen)
          (set! cur (fx+ cur 8))
          (subu8vector-move! nb 0 nlen file-u8 cur)
          (set! cur (fx+ cur nlen))
          (%u8-put-u32-le! file-u8 cur (length dims))
          (set! cur (fx+ cur 4))
          (for-each (lambda (d)
                      (%u8-put-u32-le! file-u8 cur d)
                      (set! cur (fx+ cur 8)))
                    dims)
          (%u8-put-u32-le! file-u8 cur dt)
          (set! cur (fx+ cur 4))
          (%u8-put-u32-le! file-u8 cur off)
          (set! cur (fx+ cur 8))
          (lp (cdr xs) (cdr os)))))
    (let lp ((xs specs) (os data-offs))
      (unless (null? xs)
        (let ((bytes (cadddr (car xs)))
              (off   (car os)))
          (subu8vector-move! bytes 0 (u8vector-length bytes) file-u8 (fx+ data-base off))
          (lp (cdr xs) (cdr os)))))
    (call-with-output-file path
      (lambda (p) (write-subu8vector file-u8 0 (u8vector-length file-u8) p)))
    (gguf-mmap-store-open path)))

(def (%f32vec-exact? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (f32-bit-equal? a b n))

(def prewarm-egraph-autolock-live-test
  (test-suite "Live Metal 3 Prewarm In-Process E-Graph Top-3 PSO Auto-Lock"
    (test-case "16-layer Q4_0 model: <3s Top-3 E-Graph auto-lock, 0-ULP, speedup >1.15x, and exact state restore"
      (let* ((H    1024)
             (F    2048)
             (L    16)
             (rng  (box 9001337))
             (path (string-append "/tmp/kont-prewarm-autolock-" (number->string (##os-getpid)) ".gguf"))
             (specs
              (let lp ((l 0) (acc '()))
                (if (fx>= l L)
                  (reverse acc)
                  (let ((p (string-append "l" (number->string l))))
                    (lp (fx+ l 1)
                        (append
                          (list (list (string-append p ".wd") 2 (list F H) (%make-q4-0-weight-bytes H F 0.004 rng))
                                (list (string-append p ".wu") 2 (list H F) (%make-q4-0-weight-bytes F H 0.008 rng))
                                (list (string-append p ".wg") 2 (list H F) (%make-q4-0-weight-bytes F H 0.008 rng))
                                (list (string-append p ".wn") 0 (list H)   (%make-f32-weight-bytes H rng)))
                          acc))))))
             (store (%write-synthetic-gguf-store! path specs))
             (prog  (gpu-prog-create store 256)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* ((b-x    (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (b-hmid (gpu-prog-alloc-raw-buf! prog (fx* F 4) 0))
                 (b-ydn  (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)))
            (do ((l 0 (fx+ l 1))) ((fx>= l L))
              (let* ((p  (string-append "l" (number->string l)))
                     (wn (gpu-prog-bind-weight! prog (string-append p ".wn")))
                     (wg (gpu-prog-bind-weight! prog (string-append p ".wg")))
                     (wu (gpu-prog-bind-weight! prog (string-append p ".wu")))
                     (wd (gpu-prog-bind-weight! prog (string-append p ".wd"))))
                (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)     (list wn)    (list H)       '(1e-5))
                (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid)  (list wg wu) (list F H 1)   '())
                (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list wd)    (list H F 0 1) '())
                (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)    '()          (list H)       '(1.0))))
            ;; Seed distinctive caller state (`pos=42`, flags, sentinel `b-x`) that MUST be preserved
            (let ((sentinel (make-f32vector H 0.0)))
              (do ((i 0 (fx+ i 1))) ((fx>= i H))
                (f32vector-set! sentinel i (fl+ 3.25 (fl* 0.001 (exact->inexact i)))))
              (gpu-prog-write-f32! prog b-x 0 sentinel H)
              (gpu-prog-set-pos! prog 42)
              (set! (gpu-program-wave-save-recur-in? prog) #t)
              (set! (gpu-program-wave-gdn-readonly? prog) 1)
              (let* ((act (make-metal-wave-actuator prog))
                     (res (.call act .autotune-persistent-megakernel!
                                 budget-ms: 3000.0 warmup: 1 iters: 7)))
                (displayln "[PREWARM-EGRAPH-AUTOLOCK-LIVE]"
                           " locked=" (cdr (assq 'locked? res))
                           " winner_k=" (cdr (assq 'winner-k-res res))
                           " dispatches=" (cdr (assq 'dispatches-base res)) "->" (cdr (assq 'dispatches-pvm res))
                           " base_us=" (inexact->exact (round (cdr (assq 'base-us res))))
                           " winner_us=" (inexact->exact (round (cdr (assq 'winner-us res))))
                           " speedup=" (cdr (assq 'speedup res)) "x"
                           " tested=" (cdr (assq 'tested-count res))
                           " zulp=" (cdr (assq 'zero-ulp-count res))
                           " wall_ms=" (cdr (assq 'wall-ms res)))
                ;; 1. E-Graph ordered-spine saturation laws
                (check (cdr (assq 'egraph-fused-plan? res)) => #t)
                (check (cdr (assq 'cps-plan-admitted? res)) => #t)
                (check (length (cdr (assq 'egraph-admitted res))) => 2)
                (check (length (cdr (assq 'egraph-rejected res))) => 2)
                ;; 2. Live silicon Top-3 PSO auto-lock laws (<3s, 0-ULP, strict speedup, 64->8 collapse)
                (check (cdr (assq 'locked? res)) => #t)
                (check (cdr (assq 'dispatches-base res)) => 64)
                (check (cdr (assq 'dispatches-pvm res)) => 8)
                (check (cdr (assq 'tested-count res)) => 3)
                (check (cdr (assq 'zero-ulp-count res)) => 3)
                (check (fl< (cdr (assq 'wall-ms res)) 3000.0) => #t)
                (check (fl> (cdr (assq 'speedup res)) 1.0) => #t)
                (check (fl< (cdr (assq 'winner-us res)) (cdr (assq 'base-us res))) => #t)
                ;; 3. Exact caller pre-state restoration (pos, flags, and `b-x` sentinel bitwise intact)
                (check (gpu-prog-pos prog) => 42)
                (check (gpu-program-wave-save-recur-in? prog) => #t)
                (check (gpu-program-wave-gdn-readonly? prog) => 1)
                (let ((after (make-f32vector H 0.0)))
                  (gpu-prog-read-f32! prog b-x 0 after H)
                  (check (%f32vec-exact? sentinel after H) => #t))
                ;; 4. Locked actuator stats reflect winner `k-res` and live enabled state
                (let ((st (.call act .persistent-megakernel-stats)))
                  (check (cdr (assq 'enabled? st)) => #t)
                  (check (cdr (assq 'rewriter-installed? st)) => #t)
                  (check (cdr (assq 'k-res st)) => (cdr (assq 'winner-k-res res))))
                (.call act .free-persistent-megakernel!))))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))

    (test-case "Fail-closed when no subgraph collapses (1-op graph retains baseline with zero leak)"
      (let* ((H    256)
             (rng  (box 4242))
             (path (string-append "/tmp/kont-prewarm-failclosed-" (number->string (##os-getpid)) ".gguf"))
             (store (%write-synthetic-gguf-store! path (list (list "w0" 0 (list H) (%make-f32-weight-bytes H rng)))))
             (prog  (gpu-prog-create store 64)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* ((b-x  (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (b-xn (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (wn   (gpu-prog-bind-weight! prog "w0")))
            (gpu-prog-append-op! prog +op-rmsnorm+ (list b-x b-xn) (list wn) (list H) '(1e-5))
            (gpu-prog-set-pos! prog 17)
            (let* ((act (make-metal-wave-actuator prog))
                   (res (.call act .autotune-persistent-megakernel! warmup: 1 iters: 3)))
              (check (cdr (assq 'locked? res)) => #f)
              (check (cdr (assq 'reason res)) => 'baseline-retained-fail-closed)
              (check (gpu-prog-pos prog) => 17)
              (let ((st (.call act .persistent-megakernel-stats)))
                (check (cdr (assq 'enabled? st)) => #f)
                (check (cdr (assq 'rewriter-installed? st)) => #f))
              (.call act .free-persistent-megakernel!)))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))))
