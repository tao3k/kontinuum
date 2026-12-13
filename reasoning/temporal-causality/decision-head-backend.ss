;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Hardware-Agnostic Device Backend Layer for `DecisionHead`
;;; (`reasoning/temporal-causality/decision-head-backend.ss`).
;;;
;;; Replaces backend-specific modules with a single Profile-driven accelerator
;;; mount & execution engine:
;;;   - ZERO hardcoded backend/shader strings: resolves any `Profiles.platforms`
;;;     hardware profile or `DecisionHeadBackendProfile.` (Apple Metal, NVIDIA
;;;     CUDA, portable CPU, or any future accelerator extended via `.mix`).
;;;   - Dynamically supports ALL 3 `DecisionHeadKindSymbol` architectures
;;;     (`option-set-interactor-bilinear`, `linear-probe`, `mlp-verifier`)
;;;     for ANY hidden/set/layer/head/FFN geometry.
;;;   - Exclusive Actor-Fanout UMA mount lease (`DecisionHeadUmaLeaseEngine.`) +
;;;     M22 zero-copy resident execution (`decision-head-eval-device-resident!`)
;;;     over reset-immune `storage-kind = 0` device buffers, with clean automatic
;;;     CPU fallback when the resolved profile is `'portable-cpu` or no compiled
;;;     device kernel source is attached.
;;;   - Strictly ZERO direct C/FFI imports (uses only `runtime/decode/device-program.ss`).

(import :tao3k/kontinuum/std/ops/completion-gate
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        "decision-head.ss"
        "decision-head-backend-profiles.ss")

(export
  (struct-out decision-head-device-mount)
  decision-head-mount-backend!
  with-decision-head-device-lease!
  decision-head-device-mount-lease-telemetry
  decision-head-eval-device
  decision-head-eval-device-resident!
  decision-head-verify-backend-parity!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%align-to n align)
  (let ((m (fx- align 1)))
    (fxand (fx+ n m) (fxnot m))))

(def (%act->linear-mode act)
  (case act
    ((silu) 3)
    ((relu) 4)
    (else   1)))

;; ============================================================================
;; Pure-Scheme Blind Tape Record Helpers (Match `kont_gpu_dispatch_t` 1:1)
;; ============================================================================

(def (%put-u32! u off val)
  (let ((v (bitwise-and val #xFFFFFFFF)))
    (u8vector-set! u off          (bitwise-and v #xFF))
    (u8vector-set! u (fx+ off 1)  (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u (fx+ off 2)  (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u (fx+ off 3)  (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (%encode-tg! tape idx pso gx gy gz bx by bz bufs imms)
  (let ((base (fx* idx +dev-disp-bytes+)))
    (do ((i 0 (fx+ i 1))) ((fx>= i +dev-disp-bytes+))
      (u8vector-set! tape (fx+ base i) 0))
    (%put-u32! tape base          +dev-disp-tg+)
    (%put-u32! tape (fx+ base 4)  pso)
    (%put-u32! tape (fx+ base 8)  gx)
    (%put-u32! tape (fx+ base 12) gy)
    (%put-u32! tape (fx+ base 16) gz)
    (%put-u32! tape (fx+ base 20) bx)
    (%put-u32! tape (fx+ base 24) by)
    (%put-u32! tape (fx+ base 28) bz)
    (let lp ((bs bufs) (j 0))
      (if (null? bs)
        (u8vector-set! tape (fx+ base 40) j)
        (let* ((e  (car bs))
               (sl (car e))
               (bh (cadr e))
               (bo (caddr e)))
          (%put-u32! tape (fx+ base 44 (fx* j 4)) bh)
          (%put-u32! tape (fx+ base 92 (fx* j 4)) bo)
          (u8vector-set! tape (fx+ base 140 j) sl)
          (lp (cdr bs) (fx+ j 1)))))
    (let lp ((is imms) (j 0) (io 0))
      (if (null? is)
        (u8vector-set! tape (fx+ base 41) j)
        (let ((sl (caar is)) (val (cadar is)))
          (u8vector-set! tape (fx+ base 152 j) sl)
          (u8vector-set! tape (fx+ base 160 j) io)
          (u8vector-set! tape (fx+ base 168 j) 4)
          (%put-u32! tape (fx+ base 176 io) val)
          (lp (cdr is) (fx+ j 1) (fx+ io 4)))))))

;; ============================================================================
;; Persistent Hardware-Agnostic Device Mount Descriptor (Multi-Kind)
;; ============================================================================

(defstruct decision-head-device-mount
  (backend-profile
   backend-id
   prog
   head-kind
   w-buf act-buf
   max-k max-hd
   pso-linear pso-add-q pso-ln pso-attn pso-bilinear pso-concat pso-scale
   off-qpw off-qpb off-opw off-opb off-qcw off-ocw
   blk-offs
   off-pw off-pb has-pb?
   off-m0w off-m0b has-m0b?
   off-m2w off-m2b has-m2b?
   a-qh a-oh a-concat a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
   tape-u8 logits-f32
   mount-ms
   mount-mu uma-lease
   resident?)
  final: #t)

(def (%dh-actor-id)
  (fxmax 1 (fxand (##object->serial-number (current-thread)) #x3FFFFFFF)))

;; Exclusive actor device mount lease spanning zero-copy blits + tape eval.
(def (with-decision-head-device-lease! mnt thunk)
  (let ((mu  (decision-head-device-mount-mount-mu mnt))
        (ul  (decision-head-device-mount-uma-lease mnt))
        (aid (%dh-actor-id)))
    (when (fx> (uma-lease-owner ul) 0)
      (uma-lease-record-wait-contention! ul))
    (with-completion-fifo-gate mu
      (unless (decision-head-device-mount-resident? mnt)
        (error "with-decision-head-device-lease!: device mount is not resident" aid))
      (let-values (((ok? lgen) (uma-lease-try-acquire! ul aid)))
        (unless ok?
          (error "with-decision-head-device-lease!: exclusive device lease violation" aid))
        (unwind-protect (thunk aid lgen)
          (uma-lease-release! ul aid))))))

(def (decision-head-device-mount-lease-telemetry mnt)
  (uma-lease-telemetry (decision-head-device-mount-uma-lease mnt)))

(def (%try-resolve-gpu-prog prog-or-sess)
  (cond
    ((gpu-program? prog-or-sess) prog-or-sess)
    ((and (vector? prog-or-sess) (> (vector-length prog-or-sess) 2)
          (gpu-program? (vector-ref prog-or-sess 2)))
     (vector-ref prog-or-sess 2))
    (else #f)))

;; Mount ANY `decision-head` (all 3 `DecisionHeadKindSymbol`s, ANY geometry)
;; using the resolved `DecisionHeadBackendProfile.` (from a backend profile,
;; `Profiles.platforms` hardware record, backend symbol, or host auto-detect).
(def (decision-head-mount-backend! head prog-or-sess (backend-spec #f) (max-k-opt #f))
  (let* ((t0     (%now-ms))
         (bprof  (resolve-decision-head-backend-profile backend-spec))
         (bid    (.@ bprof backend))
         (ksrc   (.@ bprof kernel-source))
         (knames (.@ bprof kernel-names))
         (align  (.@ bprof align-bytes))
         (max-hd (.@ bprof max-head-dim))
         (mk     (fxmin (.@ bprof max-options)
                        (fxmax 2 (if (fixnum? max-k-opt) max-k-opt (.@ bprof max-options)))))
         (prog   (%try-resolve-gpu-prog prog-or-sess))
         (kind   (decision-head-head-kind head)))
    (if (or (not (.@ bprof zero-copy-resident?))
            (fx= (string-length ksrc) 0)
            (not prog))
      ;; Portable CPU mount (or backend profile without compiled device shader bundle)
      (let ((mnt (make-decision-head-device-mount
                   bprof bid #f kind -1 -1 mk max-hd
                   -1 -1 -1 -1 -1 -1 -1
                   0 0 0 0 0 0 #f
                   0 0 #f 0 0 #f 0 0 #f
                   0 0 0 0 0 0 0 0 0 0 0 0
                   #f (make-f32vector mk 0.0)
                   (- (%now-ms) t0)
                   (make-completion-fifo-gate 'decision-head-device-mount)
                   (uma-lease-create)
                   #f)))
        (set-decision-head-backend-id! head bid)
        (set-decision-head-device-eval-fn! head #f)
        (set-decision-head-device-resident-hooks! head #f #f #f)
        mnt)
      ;; Zero-copy resident device-program mount driven strictly by `bprof`
      (let* ((H     (decision-head-input-dim head))
             (D     (decision-head-set-dim head))
             (L     (decision-head-set-layers head))
             (F     (decision-head-ffn-dim head))
             (cq?   (decision-head-concat-query? head))
             (p-lin (gpu-prog-compile-pso! prog ksrc (.@ knames linear)))
             (p-add (gpu-prog-compile-pso! prog ksrc (.@ knames add-broadcast)))
             (p-ln  (gpu-prog-compile-pso! prog ksrc (.@ knames layernorm)))
             (p-att (gpu-prog-compile-pso! prog ksrc (.@ knames set-attn)))
             (p-bil (gpu-prog-compile-pso! prog ksrc (.@ knames bilinear)))
             (p-cat (gpu-prog-compile-pso! prog ksrc (.@ knames concat-qo)))
             (p-scl (gpu-prog-compile-pso! prog ksrc (.@ knames scale-logits))))
        (when (or (< p-lin 0) (< p-add 0) (< p-ln 0) (< p-att 0) (< p-bil 0) (< p-cat 0) (< p-scl 0))
          (error "decision-head-mount-backend!: device kernel compile failed"
                 bid p-lin p-add p-ln p-att p-bil p-cat p-scl))
        (let* ((cur-off 0)
               (plan '())
               (add-w!
                (lambda (fv)
                  (let* ((off cur-off)
                         (nb  (%align-to (fx* (f32vector-length fv) 4) align)))
                    (set! cur-off (fx+ cur-off nb))
                    (set! plan (cons (cons off fv) plan))
                    off)))
               (off-qpw 0) (off-qpb 0) (off-opw 0) (off-opb 0) (off-qcw 0) (off-ocw 0)
               (blk-offs #f)
               (off-pw 0) (off-pb 0) (has-pb? #f)
               (off-m0w 0) (off-m0b 0) (has-m0b? #f)
               (off-m2w 0) (off-m2b 0) (has-m2b? #f)
               (n-disps 4))
          (case kind
            ((linear-probe)
             (set! off-pw (add-w! (decision-head-probe-w head)))
             (let ((pb (decision-head-probe-b head)))
               (when pb
                 (set! has-pb? #t)
                 (set! off-pb (add-w! pb))))
             (set! n-disps 3))
            ((mlp-verifier)
             (set! off-m0w (add-w! (decision-head-mlp0-w head)))
             (let ((b0 (decision-head-mlp0-b head)))
               (when b0
                 (set! has-m0b? #t)
                 (set! off-m0b (add-w! b0))))
             (set! off-m2w (add-w! (decision-head-mlp2-w head)))
             (let ((b2 (decision-head-mlp2-b head)))
               (when b2
                 (set! has-m2b? #t)
                 (set! off-m2b (add-w! b2))))
             (set! n-disps 4))
            (else
             (set! off-qpw (add-w! (decision-head-q-proj-w head)))
             (set! off-qpb (add-w! (decision-head-q-proj-b head)))
             (set! off-opw (add-w! (decision-head-o-proj-w head)))
             (set! off-opb (add-w! (decision-head-o-proj-b head)))
             (set! off-qcw (add-w! (decision-head-q-compat-w head)))
             (set! off-ocw (add-w! (decision-head-o-compat-w head)))
             (let ((blks (decision-head-blocks head)))
               (set! blk-offs (make-vector L #f))
               (do ((l 0 (fx+ l 1))) ((fx>= l L))
                 (let ((b (vector-ref blks l)))
                   (vector-set! blk-offs l
                     (vector
                       (add-w! (decision-head-block-attn-norm-w b))
                       (add-w! (decision-head-block-attn-norm-b b))
                       (add-w! (decision-head-block-in-proj-w b))
                       (add-w! (decision-head-block-in-proj-b b))
                       (add-w! (decision-head-block-out-proj-w b))
                       (add-w! (decision-head-block-out-proj-b b))
                       (add-w! (decision-head-block-ffn-norm-w b))
                       (add-w! (decision-head-block-ffn-norm-b b))
                       (add-w! (decision-head-block-ffn0-w b))
                       (add-w! (decision-head-block-ffn0-b b))
                       (add-w! (decision-head-block-ffn2-w b))
                       (add-w! (decision-head-block-ffn2-b b)))))))
             (set! n-disps (fx+ 6 (fx* 7 L)))))
          (let ((w-buf (gpu-prog-alloc-raw-buf! prog (fxmax align cur-off) 0)))
            (for-each
              (lambda (e)
                (gpu-prog-write-f32! prog w-buf (car e) (cdr e) (f32vector-length (cdr e))))
              (reverse plan))
            (let* ((a-cur 0)
                   (alloc-a! (lambda (nfloats)
                               (if (fx<= nfloats 0)
                                 0
                                 (let ((o a-cur))
                                   (set! a-cur (fx+ a-cur (%align-to (fx* nfloats 4) align)))
                                   o))))
                   (a-qh     (alloc-a! H))
                   (a-oh     (alloc-a! (fx* mk H)))
                   (a-concat (if cq? (alloc-a! (fx* mk (fx* 2 H))) 0))
                   (a-qemb   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! D) 0))
                   (a-opts   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
                   (a-norm   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
                   (a-qkv    (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk (fx* 3 D))) 0))
                   (a-attn   (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
                   (a-ffn    (if (fx> F 0) (alloc-a! (fx* mk F)) 0))
                   (a-qc     (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! D) 0))
                   (a-oc     (if (eq? kind 'option-set-interactor-bilinear) (alloc-a! (fx* mk D)) 0))
                   (a-logits (alloc-a! mk))
                   (act-buf  (gpu-prog-alloc-raw-buf! prog (fxmax align a-cur) 0))
                   (mnt
                    (make-decision-head-device-mount
                      bprof bid prog kind w-buf act-buf mk max-hd
                      p-lin p-add p-ln p-att p-bil p-cat p-scl
                      off-qpw off-qpb off-opw off-opb off-qcw off-ocw
                      blk-offs
                      off-pw off-pb has-pb?
                      off-m0w off-m0b has-m0b?
                      off-m2w off-m2b has-m2b?
                      a-qh a-oh a-concat a-qemb a-opts a-norm a-qkv a-attn a-ffn a-qc a-oc a-logits
                      (make-u8vector (fx* n-disps +dev-disp-bytes+) 0)
                      (make-f32vector mk 0.0)
                      (- (%now-ms) t0)
                      (make-completion-fifo-gate 'decision-head-device-mount)
                      (uma-lease-create)
                      #t)))
              (set-decision-head-backend-id! head bid)
              (set-decision-head-device-eval-fn!
                head
                (lambda (h qh ohs temp-ov)
                  (decision-head-eval-device mnt h qh ohs temp-ov)))
              (set-decision-head-device-resident-hooks!
                head
                (lambda (h k temp-ov (aid #f) (lgen #f))
                  (decision-head-eval-device-resident! mnt h k temp-ov aid lgen))
                (lambda ()
                  (values prog act-buf a-qh a-oh mk))
                (lambda (thunk)
                  (with-decision-head-device-lease! mnt thunk)))
              mnt)))))))

;; Shared hardware-agnostic core: executes ONE blind device tape over resident
;; `a-qh` and `a-oh[0..K-1]` inside `act-buf` for ANY of the 3 head kinds.
(def (%eval-device-core! mnt head K temp-override t0)
  (let* ((kind   (decision-head-head-kind head))
         (act    (decision-head-activation head))
         (H      (decision-head-input-dim head))
         (D      (decision-head-set-dim head))
         (L      (decision-head-set-layers head))
         (F      (decision-head-ffn-dim head))
         (NH     (decision-head-set-heads head))
         (HD     (decision-head-head-dim head))
         (cq?    (decision-head-concat-query? head))
         (max-hd (decision-head-device-mount-max-hd mnt))
         (prog   (decision-head-device-mount-prog mnt))
         (wb     (decision-head-device-mount-w-buf mnt))
         (ab     (decision-head-device-mount-act-buf mnt))
         (tape   (decision-head-device-mount-tape-u8 mnt))
         (p-lin  (decision-head-device-mount-pso-linear mnt))
         (p-add  (decision-head-device-mount-pso-add-q mnt))
         (p-ln   (decision-head-device-mount-pso-ln mnt))
         (p-att  (decision-head-device-mount-pso-attn mnt))
         (p-bil  (decision-head-device-mount-pso-bilinear mnt))
         (p-cat  (decision-head-device-mount-pso-concat mnt))
         (p-scl  (decision-head-device-mount-pso-scale mnt))
         (a-qh   (decision-head-device-mount-a-qh mnt))
         (a-oh   (decision-head-device-mount-a-oh mnt))
         (a-cat  (decision-head-device-mount-a-concat mnt))
         (a-qe   (decision-head-device-mount-a-qemb mnt))
         (a-op   (decision-head-device-mount-a-opts mnt))
         (a-nm   (decision-head-device-mount-a-norm mnt))
         (a-qkv  (decision-head-device-mount-a-qkv mnt))
         (a-at   (decision-head-device-mount-a-attn mnt))
         (a-ffn  (decision-head-device-mount-a-ffn mnt))
         (a-qc   (decision-head-device-mount-a-qc mnt))
         (a-oc   (decision-head-device-mount-a-oc mnt))
         (a-lg   (decision-head-device-mount-a-logits mnt))
         (temp   (exact->inexact (or temp-override (decision-head-temperature head))))
         (inv-t-u32 (f32->u32-bits (fl/ 1.0 temp)))
         (act-mode  (%act->linear-mode act))
         (enc-lin!
          (lambda (idx in-off w-off b-off out-off M N Kdim has-b mode)
            (%encode-tg!
              tape idx p-lin
              (fxquotient (fx+ N 3) 4) M 1
              128 1 1
              (list (list 0 ab in-off)
                    (list 1 wb w-off)
                    (list 2 wb b-off)
                    (list 3 ab out-off))
              (list (list 4 M) (list 5 N) (list 6 Kdim)
                    (list 7 has-b) (list 8 mode)))))
         (didx 0)
         (next! (lambda () (let ((r didx)) (set! didx (fx+ didx 1)) r))))
    (case kind
      ((linear-probe)
       (let ((in-off (if cq? a-cat a-oh))
             (d-in   (if cq? (fx* 2 H) H)))
         (when cq?
           (%encode-tg! tape (next!) p-cat K 1 1 256 1 1
                        (list (list 0 ab a-qh) (list 1 ab a-oh) (list 2 ab a-cat))
                        (list (list 3 H))))
         (enc-lin! (next!) in-off
                   (decision-head-device-mount-off-pw mnt)
                   (decision-head-device-mount-off-pb mnt)
                   a-lg K 1 d-in
                   (if (decision-head-device-mount-has-pb? mnt) 1 0) 0)
         (%encode-tg! tape (next!) p-scl 1 1 1 32 1 1
                      (list (list 0 ab a-lg))
                      (list (list 1 K) (list 2 inv-t-u32)))))
      ((mlp-verifier)
       (let ((in-off (if cq? a-cat a-oh))
             (d-in   (if cq? (fx* 2 H) H)))
         (when cq?
           (%encode-tg! tape (next!) p-cat K 1 1 256 1 1
                        (list (list 0 ab a-qh) (list 1 ab a-oh) (list 2 ab a-cat))
                        (list (list 3 H))))
         (enc-lin! (next!) in-off
                   (decision-head-device-mount-off-m0w mnt)
                   (decision-head-device-mount-off-m0b mnt)
                   a-ffn K F d-in
                   (if (decision-head-device-mount-has-m0b? mnt) 1 0) act-mode)
         (enc-lin! (next!) a-ffn
                   (decision-head-device-mount-off-m2w mnt)
                   (decision-head-device-mount-off-m2b mnt)
                   a-lg K 1 F
                   (if (decision-head-device-mount-has-m2b? mnt) 1 0) 0)
         (%encode-tg! tape (next!) p-scl 1 1 1 32 1 1
                      (list (list 0 ab a-lg))
                      (list (list 1 K) (list 2 inv-t-u32)))))
      (else
       (let ((eps-u32     (f32->u32-bits (decision-head-ln-eps head)))
             (inv-shd-u32 (f32->u32-bits (fl/ 1.0 (flsqrt (exact->inexact HD)))))
             (scale-u32   (f32->u32-bits (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp))))
             (attn-bx     (fxmin max-hd (fxmax 32 (fxand (fx+ HD 31) (fxnot 31)))))
             (blks        (decision-head-device-mount-blk-offs mnt)))
         (enc-lin! (next!) a-qh (decision-head-device-mount-off-qpw mnt) (decision-head-device-mount-off-qpb mnt) a-qe 1 D H 1 0)
         (enc-lin! (next!) a-oh (decision-head-device-mount-off-opw mnt) (decision-head-device-mount-off-opb mnt) a-op K D H 1 0)
         (%encode-tg! tape (next!) p-add K 1 1 256 1 1
                      (list (list 0 ab a-op) (list 1 ab a-qe))
                      (list (list 2 D)))
         (do ((l 0 (fx+ l 1))) ((fx>= l L))
           (let ((bo (vector-ref blks l)))
             (%encode-tg! tape (next!) p-ln K 1 1 256 1 1
                          (list (list 0 ab a-op)
                                (list 1 wb (vector-ref bo 0))
                                (list 2 wb (vector-ref bo 1))
                                (list 3 ab a-nm))
                          (list (list 4 D) (list 5 eps-u32)))
             (enc-lin! (next!) a-nm (vector-ref bo 2) (vector-ref bo 3) a-qkv K (fx* 3 D) D 1 0)
             (%encode-tg! tape (next!) p-att K NH 1 attn-bx 1 1
                          (list (list 0 ab a-qkv) (list 1 ab a-at))
                          (list (list 2 K) (list 3 D) (list 4 HD) (list 5 inv-shd-u32)))
             (enc-lin! (next!) a-at (vector-ref bo 4) (vector-ref bo 5) a-op K D D 1 2)
             (%encode-tg! tape (next!) p-ln K 1 1 256 1 1
                          (list (list 0 ab a-op)
                                (list 1 wb (vector-ref bo 6))
                                (list 2 wb (vector-ref bo 7))
                                (list 3 ab a-nm))
                          (list (list 4 D) (list 5 eps-u32)))
             (enc-lin! (next!) a-nm (vector-ref bo 8) (vector-ref bo 9) a-ffn K F D 1 act-mode)
             (enc-lin! (next!) a-ffn (vector-ref bo 10) (vector-ref bo 11) a-op K D F 1 2)))
         (enc-lin! (next!) a-qe (decision-head-device-mount-off-qcw mnt) 0 a-qc 1 D D 0 0)
         (enc-lin! (next!) a-op (decision-head-device-mount-off-ocw mnt) 0 a-oc K D D 0 0)
         (%encode-tg! tape (next!) p-bil K 1 1 256 1 1
                      (list (list 0 ab a-qc) (list 1 ab a-oc) (list 2 ab a-lg))
                      (list (list 3 D) (list 4 scale-u32))))))
    (let ((tk (gpu-prog-submit-tape! prog tape didx 0)))
      (when (< tk 0)
        (error "decision-head-eval-device: submit-tape failed" tk))
      (gpu-prog-wait-ticket! prog tk))
    (let* ((lg-f32   (decision-head-device-mount-logits-f32 mnt))
           (_rd      (gpu-prog-read-f32! prog ab a-lg lg-f32 K))
           (logits   (make-f64vector K 0.0))
           (probs    (make-f64vector K 0.0))
           (max-l    -1e300)
           (best-idx 0))
      (do ((k 0 (fx+ k 1))) ((fx>= k K))
        (let ((lg (f32vector-ref lg-f32 k)))
          (f64vector-set! logits k lg)
          (when (fl> lg max-l)
            (set! max-l lg)
            (set! best-idx k))))
      (let ((z (let zlp ((k 0) (acc 0.0))
                 (if (fx>= k K)
                   acc
                   (let ((e (flexp (fl- (f64vector-ref logits k) max-l))))
                     (f64vector-set! probs k e)
                     (zlp (fx+ k 1) (fl+ acc e)))))))
        (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) (fl/ 1.0 (exact->inexact K)))))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (f64vector-set! probs k (fl* (f64vector-ref probs k) inv-z)))))
      (values best-idx probs logits (- (%now-ms) t0)))))

;; Zero-Copy Resident Evaluator: enforces exclusive UMA lease & generation fence.
(def (decision-head-eval-device-resident! mnt head K (temp-override #f) (actor-id #f) (lease-gen #f))
  (let ((HD (decision-head-head-dim head)))
    (when (or (not (decision-head-device-mount-resident? mnt))
              (fx< K 2)
              (fx> K (decision-head-device-mount-max-k mnt))
              (and (eq? (decision-head-head-kind head) 'option-set-interactor-bilinear)
                   (fx> HD (decision-head-device-mount-max-hd mnt))))
      (error "decision-head-eval-device-resident!: unmounted or out-of-bounds K/HD" K HD))
    (if (and (fixnum? actor-id) (fixnum? lease-gen))
      (let ((ul (decision-head-device-mount-uma-lease mnt)))
        (unless (uma-lease-verify-resident! ul actor-id lease-gen)
          (error "decision-head-eval-device-resident!: stale or unowned device lease" actor-id lease-gen))
        (%eval-device-core! mnt head K temp-override (%now-ms)))
      (with-decision-head-device-lease!
        mnt (lambda (_aid _lg) (%eval-device-core! mnt head K temp-override (%now-ms)))))))

;; Standard Host-Input Device Evaluator (auto-fallback to CPU when non-resident or K/HD exceed bounds).
(def (decision-head-eval-device mnt head q-hidden opt-hiddens (temp-override #f))
  (let* ((H  (decision-head-input-dim head))
         (HD (decision-head-head-dim head))
         (K  (if (list? opt-hiddens)
               (length opt-hiddens)
               (fxquotient (f32vector-length opt-hiddens) H))))
    (cond
      ((fx< K 2)
       (error "decision-head-eval-device: requires at least 2 options" K))
      ((or (not (decision-head-device-mount-resident? mnt))
           (fx> K (decision-head-device-mount-max-k mnt))
           (and (eq? (decision-head-head-kind head) 'option-set-interactor-bilinear)
                (fx> HD (decision-head-device-mount-max-hd mnt))))
       (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))
      (else
       (with-decision-head-device-lease!
         mnt
         (lambda (_aid _lg)
           (let ((t0   (%now-ms))
                 (prog (decision-head-device-mount-prog mnt))
                 (ab   (decision-head-device-mount-act-buf mnt))
                 (a-qh (decision-head-device-mount-a-qh mnt))
                 (a-oh (decision-head-device-mount-a-oh mnt)))
             (gpu-prog-write-f32! prog ab a-qh q-hidden H)
             (if (list? opt-hiddens)
               (let lp ((xs opt-hiddens) (i 0))
                 (when (pair? xs)
                   (gpu-prog-write-f32! prog ab (fx+ a-oh (fx* i (fx* H 4))) (car xs) H)
                   (lp (cdr xs) (fx+ i 1))))
               (gpu-prog-write-f32! prog ab a-oh opt-hiddens (fx* K H)))
             (%eval-device-core! mnt head K temp-override t0))))))))

;; Backend Parity Verifier: runs mounted device backend vs Pure-Scheme CPU reference.
(def (decision-head-verify-backend-parity! mnt head q-hidden opt-hiddens (tol 1e-3))
  (let-values (((d-idx d-probs d-logits d-ms)
                (decision-head-eval-device mnt head q-hidden opt-hiddens))
               ((c-idx c-probs c-logits c-ms)
                (decision-head-eval-cpu head q-hidden opt-hiddens)))
    (let* ((K (f64vector-length d-logits))
           (max-ldiff
            (let lp ((k 0) (acc 0.0))
              (if (fx>= k K)
                acc
                (lp (fx+ k 1)
                    (flmax acc (flabs (fl- (f64vector-ref d-logits k)
                                           (f64vector-ref c-logits k))))))))
           (max-pdiff
            (let lp ((k 0) (acc 0.0))
              (if (fx>= k K)
                acc
                (lp (fx+ k 1)
                    (flmax acc (flabs (fl- (f64vector-ref d-probs k)
                                           (f64vector-ref c-probs k))))))))
           (ok? (and (fx= d-idx c-idx) (fl<= max-ldiff (exact->inexact tol)))))
      (list (cons 'parity-ok? ok?)
            (cons 'backend (decision-head-device-mount-backend-id mnt))
            (cons 'device-idx d-idx)
            (cons 'cpu-idx c-idx)
            (cons 'max-logit-diff max-ldiff)
            (cons 'max-prob-diff max-pdiff)
            (cons 'device-ms d-ms)
            (cons 'cpu-ms c-ms)
            (cons 'speedup (fl/ c-ms (flmax 0.01 d-ms)))))))
