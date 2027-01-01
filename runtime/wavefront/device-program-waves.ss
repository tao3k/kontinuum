;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme GPU Wave Staging, KV Tree Compaction & Recurrent Snapshot/Replay
;;; (`runtime/wavefront/device-program-waves.ss`).
;;;
;;; Companion wave-execution layer over `runtime/wavefront/device-program.ss`
;;; talking to hardware strictly through `csrc/ffi-gpu-device.ss`.

(import (only-in :clan/poo/object .@ .has?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! pack-gpu-dispatch-256b!
                 pack-gpu-blit-copy-256b!
                 pack-gpu-barrier-256b!
                 tape-record-set-concurrent!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 active-execution-platform
                 platform-max-parallel-holes)
        "ple-host-gather.ss"
        "device-program.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  recur-replay-kernel-kind
  recur-replay-stage4-concurrent-admissible?
  recur-replay-adaptive-scratch-width
  gpu-prog-begin-wave!
  gpu-prog-end-wave!
  gpu-prog-compact-emuu-kv-plan!
  gpu-prog-compact-emuu-kv-dual-plan!
  gpu-prog-recur-snapshot!
  gpu-prog-recur-restore!
  gpu-prog-recur-replay!
  gpu-prog-recur-restore-and-replay!
  gpu-prog-commit-wave-1cb!
  gpu-prog-commit-wave-1cb-async!
  gpu-prog-advance-ple-host!)

(def +emmu-kv-plan-bytes+     1120)
(def +emmu-kv-off-acc+        768)
(def +emmu-kv-off-spine-pos0+ 1032)
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%get-u32-le u off)
  (bitwise-ior
    (u8vector-ref u off)
    (arithmetic-shift (u8vector-ref u (+ off 1)) 8)
    (arithmetic-shift (u8vector-ref u (+ off 2)) 16)
    (arithmetic-shift (u8vector-ref u (+ off 3)) 24)))
(def (%put-u32! u off val) (u8-put-u32-le! u off val))
(def (%sync-wait-release! prog tk) (let ((rc (gpu-prog-wait-ticket! prog tk))) (gpu-prog-release-tickets! prog) rc))
(def (%write-blit-copy! tape idx src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (pack-gpu-blit-copy-256b! tape idx src-h dst-h sz src-off dst-off))
(def (%write-compute-rec! tape idx kind pso gx gy gz bx by bz bufs imms)
  (pack-gpu-dispatch-256b! tape idx kind pso gx gy gz bx by bz bufs imms))

;; Pure Lean-bound GDN recurrent replay kernel selector (`recurReplayKernelForWidth` in
;; `PhaseADeterministicLeverageSafety.lean`): selects register-resident `b1` (`n-acc = 1`)
;; or `narrow-b` (`2 <= n-acc <= 16`, 4x faster than wide `mg_gdn_recurrence_b`) when `dk = 128`.
(def (recur-replay-kernel-kind (n-acc : :fixnum) (dk : :fixnum)
                               (has-b1? : :boolean) (has-narrow? : :boolean)) => :symbol
  (cond
    ((and (fx= n-acc 1) (fx= dk 128) has-b1?) 'b1)
    ((and (fx>= n-acc 2) (fx<= n-acc 16) (fx= dk 128) has-narrow?) 'narrow-b)
    (else 'wide-b)))

;; Pure Lean-bound Stage-4 concurrent GDN replay gate (`recurReplayStage4ConcurrentAdmissible`
;; in `PhaseADeterministicLeverageSafety.lean`): admits concurrent Stage-4 dispatches iff a
;; dedicated disjoint per-layer scratch `y_out` buffer covers `1 <= n-acc <= max-scratch-b`.
(def (recur-replay-stage4-concurrent-admissible?
       (n-gdn : :fixnum) (n-acc : :fixnum) (max-scratch-b : :fixnum)
       (has-scratch-buf? : :boolean)) => :boolean
  (and has-scratch-buf? (fx> n-gdn 0) (fx>= n-acc 1) (fx<= n-acc max-scratch-b)))

;; Demand-driven adaptive dyadic recurrent scratch-width planner (zero hardcoded width).
(def (%next-pow2-fixnum (x : :fixnum)) => :fixnum
  (let lp ((p 1)) (if (fx>= p x) p (lp (fxarithmetic-shift-left p 1)))))

(def (recur-replay-adaptive-scratch-width
       (cur-width : :fixnum) (n-acc : :fixnum) (plat-cap : :fixnum)
       (n-gdn : :fixnum) (row-bytes : :fixnum) (byte-budget : :fixnum)) => :fixnum
  (if (or (fx<= n-acc 0) (fx<= plat-cap 0) (fx<= n-gdn 0)
          (fx<= row-bytes 0) (fx<= byte-budget 0))
    0
    (let* ((per-step (* n-gdn row-bytes))
           (mem-cap  (quotient byte-budget per-step))
           (eff-cap  (fxmin plat-cap mem-cap)))
      (cond
        ((fx> n-acc eff-cap) 0)
        ((and (fx>= cur-width n-acc) (fx<= cur-width eff-cap)) cur-width)
        (else (fxmin eff-cap (%next-pow2-fixnum n-acc)))))))

(def (%platform-recur-scratch-budget-bytes) => :fixnum
  (let ((plat (active-execution-platform)))
    (cond
      ((and plat (.has? plat recur-scratch-budget-bytes))
       (let ((v (.@ plat recur-scratch-budget-bytes)))
         (if (fixnum? v) (fxmax 0 v) 4194304)))
      ((and plat (.@ plat unified-memory?))
       4194304)
      (else
       16777216))))

;; Demand-driven dyadic allocator for disjoint per-layer recurrent `y_out` scratch
;; stored in `recur-tape-cache` under `'recur-y-scratch` as `#(handle y-str width bid)`.
(def (%ensure-recur-replay-y-scratch! prog gdn-rec-ops (n-acc : :fixnum))
  (let* ((cache (gpu-program-recur-tape-cache prog))
         (hit   (hash-get cache 'recur-y-scratch))
         (n-gdn (length gdn-rec-ops)))
    (if (or (fx<= n-gdn 0) (fx<= n-acc 0))
      #f
      (let* ((cur-b   (if (vector? hit) (vector-ref hit 2) 0))
             (old-bid (if (and (vector? hit) (>= (vector-length hit) 4)) (vector-ref hit 3) -1))
             (max-row (let lp ((xs gdn-rec-ops) (m 0))
                        (if (null? xs) m
                          (let* ((op (cdar xs))
                                 (rb (* (u32vector-ref op 26) (u32vector-ref op 27) 4)))
                            (lp (cdr xs) (max m rb))))))
             (plat    (active-execution-platform))
             (p-cap   (platform-max-parallel-holes #t plat))
             (budget  (%platform-recur-scratch-budget-bytes))
             (tgt-b   (recur-replay-adaptive-scratch-width cur-b n-acc p-cap n-gdn max-row budget)))
        (cond
          ((fx<= tgt-b 0) #f)
          ((and (vector? hit) (fx= tgt-b cur-b)) hit)
          (else
           (let* ((y-str (* max-row tgt-b))
                  (tot   (* n-gdn y-str))
                  (bid   (if (> tot 0) (gpu-prog-alloc-raw-buf! prog tot 1) -1)))
             (if (< bid 0)
               #f
               (begin
                 (when (>= old-bid 0)
                   (hash-clear! cache)
                   (gpu-prog-free-buf! prog old-bid))
                 (let ((v (vector (bitwise-ior +dev-buf-device+ bid) y-str tgt-b bid)))
                   (hash-put! cache 'recur-y-scratch v)
                   v))))))))))

;; Stage-batched concurrent GDN replay emitter:
;;   Stage 1 (concurrent, `cmp?` only): all per-layer `qkv` + `ba` row compacts -> 1 barrier
;;   Stage 2 (concurrent): all `mg_gdn_conv1d_silu_b` across disjoint `(gdn-qkv[gi], conv_state[gi])` -> 1 barrier
;;   Stage 3 (concurrent): all `mg_gdn_l2norm_qk_b` across disjoint `gdn-qkv[gi]` -> 1 barrier
;;   Stage 4 (concurrent when `y-scratch` covers `n-acc`, else serial): all `mg_gdn_recurrence_{b1,narrow_b,b}`
;;           with per-layer disjoint `y_out` slices (`0` WAW hazard, `0-ULP` identical `S_state`).
(def (%emit-gdn-stage-batched-replay!
       tape nd0 gdn-conv-ops gdn-l2-ops gdn-rec-ops
       gdn-qkv gdn-ba plan-b n-acc cmp?
       p-cmp p-conv p-l2 p-b1 p-narrow p-wide hw (y-scratch #f))
  (let ((nd nd0)
        (n-gdn (length gdn-rec-ops)))
    (when (and cmp? (>= p-cmp 0) (or (pair? gdn-conv-ops) (pair? gdn-rec-ops)))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr)) (sf (quotient (u32vector-ref op 37) 4)))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp sf 1 1 256 1 1
              `((0 ,(vector-ref gdn-qkv gi)) (1 ,plan-b)) `((2 ,sf)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-conv-ops)
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr)) (ba-f (* 2 (u32vector-ref op 26))))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp ba-f 1 1 64 1 1
              `((0 ,(vector-ref gdn-ba gi)) (1 ,plan-b)) `((2 ,ba-f)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-rec-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (when (and (pair? gdn-conv-ops) (>= p-conv 0))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr))
                 (nch (u32vector-ref op 25)) (sf (quotient (u32vector-ref op 37) 4)))
            (%write-compute-rec! tape nd +dev-disp-threads+ p-conv nch 1 1 256 1 1
              `((0 ,(vector-ref gdn-qkv gi)) (1 ,(u32vector-ref op 2)) (2 ,(hw (u32vector-ref op 9))) (6 ,plan-b))
              `((3 ,nch) (4 ,sf) (5 ,n-acc) (7 0)))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-conv-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (when (and (pair? gdn-l2-ops) (>= p-l2 0))
      (for-each
        (lambda (pr)
          (let ((gi (car pr)) (op (cdr pr)))
            (%write-compute-rec! tape nd +dev-disp-tg+ p-l2 (* 2 (u32vector-ref op 25)) n-acc 1 128 1 1
              `((0 ,(vector-ref gdn-qkv gi)))
              `((1 ,(u32vector-ref op 25)) (2 ,(u32vector-ref op 26)) (3 ,(quotient (u32vector-ref op 37) 4)) (4 ,(u32vector-ref op 33))))
            (tape-record-set-concurrent! tape nd #t)
            (set! nd (+ nd 1))))
        gdn-l2-ops)
      (pack-gpu-barrier-256b! tape nd)
      (set! nd (+ nd 1)))
    (let* ((y-ok?   (and (vector? y-scratch)
                         (recur-replay-stage4-concurrent-admissible?
                           n-gdn n-acc (vector-ref y-scratch 2) #t)))
           (y-hand  (if y-ok? (vector-ref y-scratch 0) 0))
           (y-str   (if y-ok? (vector-ref y-scratch 1) 0)))
      (for-each
        (lambda (pr)
          (let* ((gi (car pr)) (op (cdr pr))
                 (nk (u32vector-ref op 25)) (nv (u32vector-ref op 26)) (dk (u32vector-ref op 27))
                 (ga (u32vector-ref op 28)) (f0 (u32vector-ref op 33))
                 (kind (recur-replay-kernel-kind n-acc dk (>= p-b1 0) (>= p-narrow 0)))
                 (y-arg (if y-ok? `(6 ,y-hand ,(* gi y-str)) `(6 ,(u32vector-ref op 4))))
                 (base-bufs `((0 ,(vector-ref gdn-qkv gi)) (1 ,(vector-ref gdn-ba gi))
                              (2 ,(hw (u32vector-ref op 9))) (3 ,(hw (u32vector-ref op 10)))
                              (4 ,(hw (u32vector-ref op 11))) (5 ,(u32vector-ref op 3)) ,y-arg)))
            (case kind
              ((b1)
               (%write-compute-rec! tape nd +dev-disp-tg+ p-b1 nv 1 1 512 1 1
                 base-bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,ga) (11 ,f0)))
               (when y-ok? (tape-record-set-concurrent! tape nd #t))
               (set! nd (+ nd 1)))
              ((narrow-b)
               (%write-compute-rec! tape nd +dev-disp-tg+ p-narrow nv 1 1 512 1 1
                 base-bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,ga) (12 ,f0)))
               (when y-ok? (tape-record-set-concurrent! tape nd #t))
               (set! nd (+ nd 1)))
              (else
               (when (>= p-wide 0)
                 (%write-compute-rec! tape nd +dev-disp-tg+ p-wide nv (if (= dk 128) 2 1) 1 (if (= dk 128) 512 128) 1 1
                   (append base-bufs `((13 ,plan-b)))
                   `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,ga) (12 ,f0)))
                 (when y-ok? (tape-record-set-concurrent! tape nd #t))
                 (set! nd (+ nd 1)))))))
        gdn-rec-ops))
    nd))

(def (%prog-max-moe-h prog)
  (let ((cached (gpu-program-max-moe-h prog)))
    (if (> cached 0)
      cached
      (let* ((ops (%ensure-ops-vec! prog)) (n (vector-length ops)) (mh 0))
        (do ((i 0 (+ i 1))) ((= i n))
          (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
            (when (or (= k +mg-op-router-topk+) (= k +mg-op-moe-down-acc+))
              (set! mh (max mh (u32vector-ref op 25))))))
        (let ((res (if (> mh 0) mh 4096)))
          (set! (gpu-program-max-moe-h prog) res)
          res)))))

(def (gpu-prog-begin-wave! prog toks-s32 n save-rec plan-u8-opt)
  (cond
    ((<= n 0) -1)
    ((>= (+ (gpu-program-pos prog) n) (gpu-program-max-seq prog)) -2)
    ((and plan-u8-opt (< (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)) -2)
    ;; Fail-closed `[RED-NEG 126]`: recurrent saved-input buffers are decode-bounded
    ;; (`<= +default-lean-batch-cap+`); oversized `save-rec` waves can never overflow.
    ((and (not (= save-rec 0)) (> n +default-lean-batch-cap+)) -5)
    (else
     (gpu-prog-ensure-batch-capacity! prog n)
     (%ensure-recur-scanned! prog)
     (set! (gpu-program-wave-t0-ms prog) (%now-ms))
     (when (gpu-program-has-moe? prog)
       (let* ((mh   (%prog-max-moe-h prog))
              (need (* n 8 mh 4)))
         (when (> need (gpu-program-moe-tmp-bytes prog))
           (let ((old (gpu-program-moe-tmp-buf prog))
                 (nb  (gpu-prog-alloc-raw-buf! prog need 1)))
             (set! (gpu-program-moe-tmp-buf prog) nb)
             (set! (gpu-program-moe-tmp-bytes prog) need)
             (when (>= old 0) (gpu-prog-free-buf! prog old))))))
     (let ((pbuf (%active-plan-buf prog)))
       (if plan-u8-opt
         (begin
           (set! (gpu-program-last-plan-linear? prog) #f)
           (gpu-prog-write-u8! prog pbuf 0 plan-u8-opt +emmu-kv-plan-bytes+))
         (let ((pu (gpu-program-tmp-plan-u8 prog)))
           (if (gpu-program-last-plan-linear? prog)
             (begin
               (%put-u32! pu 0 0)
               (%put-u32! pu 4 (gpu-program-pos prog))
               (%put-u32! pu 8 n)
               (gpu-prog-write-u8! prog pbuf 0 pu 12))
             (begin
               (u8vector-fill! pu 0)
               (%put-u32! pu 0 0)
               (%put-u32! pu 4 (gpu-program-pos prog))
               (%put-u32! pu 8 n)
               (gpu-prog-write-u8! prog pbuf 0 pu +emmu-kv-plan-bytes+)
               (set! (gpu-program-last-plan-linear? prog) #t))))))
     (let ((tu    (gpu-program-tmp-toks-u32 prog))
           (wtoks (gpu-program-recur-wave-toks prog))
           (V     (gpu-program-vocab-size prog)))
       (do ((b 0 (+ b 1))) ((= b n))
         (let ((tk (s32vector-ref toks-s32 b)))
           (u32vector-set! tu b (if (and (>= tk 0) (or (= V 0) (< tk V))) tk 0))
           (s32vector-set! wtoks b tk)))
       (gpu-prog-write-u32! prog (%active-toks-buf prog) 0 tu n))
     (when (gpu-program-oopp-compacted? prog)
       (let* ((op   (gpu-program-tmp-oopp-pos-u32 prog))
              (p0   (gpu-program-pos prog))
              (get32 (lambda (u off)
                       (bitwise-ior
                         (u8vector-ref u off)
                         (arithmetic-shift (u8vector-ref u (+ off 1)) 8)
                         (arithmetic-shift (u8vector-ref u (+ off 2)) 16)
                         (arithmetic-shift (u8vector-ref u (+ off 3)) 24))))
              (mode (if plan-u8-opt (get32 plan-u8-opt 1024) 0))
              (bp   (if (and plan-u8-opt (= mode 2)) (get32 plan-u8-opt 1032) p0)))
         (do ((b 0 (+ b 1))) ((= b n))
           (u32vector-set! op b
             (if (and plan-u8-opt (not (= mode 0)))
               (+ bp (get32 plan-u8-opt (+ 512 (* b 4))))
               (+ p0 b))))
         (gpu-prog-write-u32! prog (%active-oopp-buf prog) 16384 op n)))
     (let* ((has-r?   (pair? (gpu-program-recur-entries prog)))
            (is-tree? (and plan-u8-opt (= (u8vector-ref plan-u8-opt 1024) 1)))
            (save?    (and (not (= save-rec 0)) has-r? (> n 1)))
            (ro-mode  (if (and has-r? (>= n 1) (<= n 16)
                               (or is-tree? (and (> n 1) (= save-rec 2))))
                        (if is-tree? 2 1)
                        0))
            (ro?      (> ro-mode 0)))
       (set! (gpu-program-recur-wave-B prog) n)
       (set! (gpu-program-wave-save-recur-in? prog) save?)
       (set! (gpu-program-wave-gdn-readonly? prog) ro-mode)
       (when save? (set! (gpu-program-recur-inputs-saved? prog) #f))
       (when (or save? ro?)
         (let ((ple (gpu-program-ple prog)))
           (when ple
             (set! (ple-host-state-saved-x-tm1 ple) (ple-host-state-x-tm1 ple))
             (set! (ple-host-state-saved-x-tm2 ple) (ple-host-state-x-tm2 ple))))
         (set! (gpu-program-recur-snap-pos0 prog) (gpu-program-pos prog))))
     (let ((ple (gpu-program-ple prog)))
       (when ple
         (let* ((tbuf     (gpu-prog-active-ple-buf prog))
                (stride-f (quotient (vector-ref (gpu-program-buf-strides prog) tbuf) 4))
                (need-f   (* n stride-f))
                (out-f    (let ((cur (ple-host-state-out-f32 ple)))
                            (if (>= (f32vector-length cur) need-f)
                              cur
                              (let ((nv (make-f32vector need-f 0.0)))
                                (set! (ple-host-state-out-f32 ple) nv)
                                nv)))))
           (ple-gather-batch! (gpu-program-store prog) ple toks-s32 n out-f stride-f)
           (gpu-prog-write-f32! prog tbuf 0 out-f (* n stride-f)))))
     0)))

(def (gpu-prog-end-wave! prog n run-lmhead advance-pos out-next-s32 meta4-u32)
  (if (<= n 0)
    -1
    (let* ((dt-ms (- (%now-ms) (gpu-program-wave-t0-ms prog)))
           (nan-f 0))
      (when (not (= advance-pos 0))
        (let ((ple (gpu-program-ple prog)))
          (when ple
            (set! (ple-host-state-x-tm1 ple) (ple-host-state-wave-x-tm1 ple))
            (set! (ple-host-state-x-tm2 ple) (ple-host-state-wave-x-tm2 ple))))
        (set! (gpu-program-pos prog) (+ (gpu-program-pos prog) n))
        (gpu-prog-bump-emuu-kv-tail-epoch! prog)
        (let ((lkv (gpu-program-layer-emuu-kv-pos prog)))
          (do ((l 0 (+ l 1))) ((= l (u32vector-length lkv)))
            (u32vector-set! lkv l (+ (u32vector-ref lkv l) n)))))
      (when (and (not (= run-lmhead 0))
                 (>= (gpu-program-out-tok-buf prog) 0)
                 (>= (gpu-program-out-val-buf prog) 0))
        (let ((ot (gpu-program-tmp-out-u32 prog))
              (ov (gpu-program-tmp-out-f32 prog)))
          (gpu-prog-read-u32! prog (gpu-program-out-tok-buf prog) 0 ot n)
          (gpu-prog-read-f32! prog (gpu-program-out-val-buf prog) 0 ov n)
          (do ((b 0 (+ b 1))) ((= b n))
            (unless (flfinite? (f32vector-ref ov b)) (set! nan-f 1))
            (when out-next-s32
              (s32vector-set! out-next-s32 b (u32vector-ref ot b))))))
      (when meta4-u32
        (let ((moe-e 0))
          (when (gpu-program-has-moe? prog)
            (let ((bkt (gpu-program-tmp-bkt-u32 prog)))
              (gpu-prog-read-u32! prog (gpu-program-moe-buckets-buf prog) 0 bkt 17)
              (set! moe-e (* (u32vector-ref bkt 16) 100))))
          (u32vector-set! meta4-u32 0 nan-f)
          (u32vector-set! meta4-u32 1 (max 1 (inexact->exact (round (* (max 0.001 dt-ms) 1000.0)))))
          (u32vector-set! meta4-u32 2 (gpu-program-pos prog))
          (u32vector-set! meta4-u32 3 moe-e)))
      0)))

(def (%build-kv-compact-entry prog qkv-ps pid comp? lkv alidx b0 b1)
  (let* ((nd   (length qkv-ps))
         (tape (if (= nd 0) #f (make-u8vector (* nd +dev-disp-bytes+) 0)))
         (povs '()))
    (when tape
      (let lp ((xs qkv-ps) (i 0))
        (when (pair? xs)
          (let* ((item   (car xs))
                 (op     (if (pair? item) (car item) item))
                 (pb     (if (pair? item) (if (cdr item) b0 b1) b0))
                 (stride (* (u32vector-ref op 26) (u32vector-ref op 27)))
                 (pov    (if (and comp? (< i (vector-length alidx)))
                           (u32vector-ref lkv (vector-ref alidx i)) #xFFFFFFFF)))
            (%write-compute-rec! tape i +dev-disp-threads+ pid stride 1 1 256 1 1
              `((0 ,(u32vector-ref op 4)) (1 ,(u32vector-ref op 5)) (2 ,pb))
              `((3 ,stride) (4 ,(u32vector-ref op 29)) (5 ,pov)))
            ;; Disjoint `(kv-k[i], kv-v[i])` with read-only plan buffers -> barrier-free concurrent wave.
            (tape-record-set-concurrent! tape i #t)
            (when (and comp? (< i (vector-length alidx)))
              (set! povs (cons (cons (+ (* i +dev-disp-bytes+) 184) (vector-ref alidx i)) povs))))
          (lp (cdr xs) (+ i 1)))))
    (vector tape nd povs)))

(def (%compact-emuu-kv-plan-core! prog plan-u8 lo-op hi-op async?)
  (gpu-prog-drain-pending-commit! prog)
  (if (or (not plan-u8) (< (u8vector-length plan-u8) +emmu-kv-plan-bytes+))
    (values -1 -1)
    (let ((pid (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0)))
      (if (< pid 0) (values -6 -1)
        (let* ((ops   (%ensure-ops-vec! prog)) (nops (vector-length ops))
               (lo    (max 0 lo-op)) (hi (if (< hi-op 0) nops (min nops hi-op)))
               (b0    (gpu-program-plan-buf prog)) (b1 (gpu-program-plan-buf-alt prog))
               (use-a? (and async? (>= b1 0) (not (= b1 b0))))
               (plan-b (if use-a? b1 (%active-plan-buf prog)))
               (comp? (gpu-program-oopp-compacted? prog))
               (lkv   (gpu-program-layer-emuu-kv-pos prog)) (alidx (gpu-program-oopp-attn-lidx prog))
               (cache (gpu-program-recur-tape-cache prog))
               (ckey  (list 'kv-compact lo hi comp? plan-b))
               (entry
                 (or (hash-get cache ckey)
                     (let* ((qkv-ops (let lp ((i lo) (acc '()))
                                       (if (>= i hi) (reverse acc)
                                         (let ((op (vector-ref ops i)))
                                           (lp (+ i 1) (if (= (u32vector-ref op 0) +mg-op-qkv-prep+) (cons op acc) acc))))))
                            (ent (%build-kv-compact-entry prog qkv-ops pid comp? lkv alidx plan-b plan-b)))
                       (hash-put! cache ckey ent) ent)))
               (tape (vector-ref entry 0)) (nd (vector-ref entry 1)))
          (gpu-prog-write-u8! prog plan-b 0 plan-u8 +emmu-kv-plan-bytes+)
          (if (or (not tape) (= nd 0)) (values 0 -1)
            (begin
              (for-each (lambda (pr) (%put-u32! tape (car pr) (u32vector-ref lkv (cdr pr)))) (vector-ref entry 2))
              (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd)))
                (if (< tk 0) (values -5 -1)
                  (let ((sp0 (%get-u32-le plan-u8 +emmu-kv-off-spine-pos0+)))
                    (if use-a?
                      (begin
                        (gpu-prog-invalidate-emuu-kv-from! prog (if (or comp? (<= sp0 0)) 0 sp0))
                        (gpu-prog-record-pending-commit! prog tk)
                        (values 0 tk))
                      (let ((wrc (%sync-wait-release! prog tk)))
                        (when (= wrc 0)
                          (gpu-prog-invalidate-emuu-kv-from! prog (if (or comp? (<= sp0 0)) 0 sp0)))
                        (values wrc -1)))))))))))))

(def (gpu-prog-compact-emuu-kv-plan! prog plan-u8 (lo-op 0) (hi-op -1))
  (let-values (((rc _tk) (%compact-emuu-kv-plan-core! prog plan-u8 lo-op hi-op #f))) rc))

;; Single-CB dual-plan concurrent mid-layer KV commit (`2 CB -> 1 CB`, 0 barriers):
;; stages `prefix-plan-u8` into slot-0 `plan-buf` (`[0 .. exit-op)`) and `tail-plan-u8`
;; into slot-1 `plan-buf-alt` (`[exit-op .. nops)`), compacting ALL attention layers
;; concurrently inside ONE barrier-free `MTLDispatchTypeConcurrent` command buffer.
(def (gpu-prog-compact-emuu-kv-dual-plan! prog prefix-plan-u8 tail-plan-u8 (exit-op : :fixnum))
  (gpu-prog-drain-pending-commit! prog)
  (let* ((ops (%ensure-ops-vec! prog)) (nops (vector-length ops))
         (b0  (gpu-program-plan-buf prog)) (b1 (gpu-program-plan-buf-alt prog)))
    (cond
      ((or (not prefix-plan-u8) (not tail-plan-u8)
           (< (u8vector-length prefix-plan-u8) +emmu-kv-plan-bytes+)
           (< (u8vector-length tail-plan-u8) +emmu-kv-plan-bytes+)) -1)
      ((or (< b0 0) (< b1 0) (= b0 b1) (<= exit-op 0) (>= exit-op nops))
       (let ((r1 (gpu-prog-compact-emuu-kv-plan! prog prefix-plan-u8 0 exit-op)))
         (if (= r1 0) (gpu-prog-compact-emuu-kv-plan! prog tail-plan-u8 exit-op nops) r1)))
      (else
       (let ((pid (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0)))
         (if (< pid 0) -6
           (let* ((comp? (gpu-program-oopp-compacted? prog))
                  (lkv   (gpu-program-layer-emuu-kv-pos prog)) (alidx (gpu-program-oopp-attn-lidx prog))
                  (cache (gpu-program-recur-tape-cache prog))
                  (ckey  (list 'kv-compact-dual exit-op comp? b0 b1))
                  (entry
                    (or (hash-get cache ckey)
                        (let* ((qkv-ps (let lp ((i 0) (acc '()))
                                         (if (>= i nops) (reverse acc)
                                           (let ((op (vector-ref ops i)))
                                             (lp (+ i 1)
                                                 (if (= (u32vector-ref op 0) +mg-op-qkv-prep+)
                                                   (cons (cons op (< i exit-op)) acc) acc))))))
                               (ent (%build-kv-compact-entry prog qkv-ps pid comp? lkv alidx b0 b1)))
                          (hash-put! cache ckey ent) ent)))
                  (tape (vector-ref entry 0)) (nd (vector-ref entry 1)))
             (set! (gpu-program-last-plan-linear? prog) #f)
             (gpu-prog-write-u8! prog b0 0 prefix-plan-u8 +emmu-kv-plan-bytes+)
             (gpu-prog-write-u8! prog b1 0 tail-plan-u8 +emmu-kv-plan-bytes+)
             (if (or (not tape) (= nd 0)) 0
               (begin
                 (for-each (lambda (pr) (%put-u32! tape (car pr) (u32vector-ref lkv (cdr pr)))) (vector-ref entry 2))
                 (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd)))
                   (if (< tk 0) -5
                     (let ((wrc (%sync-wait-release! prog tk)))
                       (when (= wrc 0)
                         (let ((sp0 (min (%get-u32-le prefix-plan-u8 +emmu-kv-off-spine-pos0+)
                                         (%get-u32-le tail-plan-u8 +emmu-kv-off-spine-pos0+))))
                           (gpu-prog-invalidate-emuu-kv-from! prog (if (or comp? (<= sp0 0)) 0 sp0))))
                       wrc))))))))))))

(def (%submit-recur-copy! prog to-snap? skip-gdn-s?)
  (let* ((cache (gpu-program-recur-tape-cache prog))
         (key   (list 'copy to-snap? skip-gdn-s?))
         (hit   (hash-get cache key)))
    (if hit
      (let ((nd (cdr hit)))
        (if (= nd 0) 0
          (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) (car hit) nd)))
            (if (< tk 0) -2 (begin (%sync-wait-release! prog tk) 0)))))
      (let* ((entries (gpu-program-recur-entries prog))
             (pairs   (let lp ((xs entries) (acc '()))
                        (if (null? xs) (reverse acc)
                          (let ((e (car xs)))
                            (if (and skip-gdn-s? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc)))))))
             (nd      (length pairs))
             (tape    (if (= nd 0) #f (make-u8vector (* nd +dev-disp-bytes+) 0))))
        (when tape
          (let lp ((xs pairs) (i 0))
            (when (pair? xs)
              (let ((live (vector-ref (car xs) 0)) (snap (vector-ref (car xs) 1)))
                (%write-blit-copy! tape i (if to-snap? live snap) (if to-snap? snap live)))
              (lp (cdr xs) (+ i 1)))))
        (hash-put! cache key (cons tape nd))
        (if (= nd 0) 0
          (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd)))
            (if (< tk 0) -2 (begin (%sync-wait-release! prog tk) 0))))))))

(def (%ple-restore-host! prog)
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (set! (ple-host-state-x-tm1 ple) (ple-host-state-saved-x-tm1 ple))
      (set! (ple-host-state-x-tm2 ple) (ple-host-state-saved-x-tm2 ple)))))

(def (gpu-prog-advance-ple-host! prog)
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (set! (ple-host-state-x-tm1 ple) (ple-host-state-wave-x-tm1 ple))
      (set! (ple-host-state-x-tm2 ple) (ple-host-state-wave-x-tm2 ple))))
  (void))

(def (gpu-prog-recur-snapshot! prog)
  (gpu-prog-drain-pending-commit! prog)
  (%ensure-recur-scanned! prog)
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (set! (ple-host-state-saved-x-tm1 ple) (ple-host-state-x-tm1 ple))
      (set! (ple-host-state-saved-x-tm2 ple) (ple-host-state-x-tm2 ple))))
  (set! (gpu-program-recur-snap-pos0 prog) (gpu-program-pos prog))
  (set! (gpu-program-wave-gdn-readonly? prog) 0)
  (%submit-recur-copy! prog #t #f))

(def (gpu-prog-recur-restore! prog)
  (gpu-prog-drain-pending-commit! prog)
  (%ensure-recur-scanned! prog)
  (%ple-restore-host! prog)
  (let ((ro-m (gpu-program-wave-gdn-readonly? prog)))
    (%submit-recur-copy! prog #f (and ro-m (not (equal? ro-m 0))))))

(def (%run-recur-replay-core! prog n-acc include-restore? (plan-u8-opt #f) (needs-compact? #f) (save-snap? #f) (async? #f))
  (gpu-prog-drain-pending-commit! prog)
  (%ensure-recur-scanned! prog)
  (when include-restore? (%ple-restore-host! prog))
  (cond
    ((or (<= n-acc 0) (null? (gpu-program-recur-entries prog))) (if async? (values 0 -1) 0))
    ((or (not (gpu-program-recur-inputs-saved? prog)) (> n-acc (gpu-program-recur-wave-B prog))) (if async? (values -4 -1) -4))
    (else
     (let* ((ro-m     (gpu-program-wave-gdn-readonly? prog))
            (ro?      (and ro-m (not (equal? ro-m 0))))
            (do-snap? (and save-snap? ro?))
            (pos0     (gpu-program-recur-snap-pos0 prog))
            (b0       (gpu-program-plan-buf prog)) (b1 (gpu-program-plan-buf-alt prog))
            (use-a?   (and async? (>= b1 0) (not (= b1 b0))))
            (plan-b   (if use-a? b1 (%active-plan-buf prog)))
            (cmp?     (and needs-compact? plan-u8-opt (>= (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)))
            (cache    (gpu-program-recur-tape-cache prog))
            (key      (if do-snap?
                        (list 'replay include-restore? ro? cmp? n-acc plan-b #t)
                        (list 'replay include-restore? ro? cmp? n-acc plan-b)))
            (hit      (hash-get cache key))
            (entry
              (or hit
                  (let* ((ops     (%ensure-ops-vec! prog)) (nops (vector-length ops))
                         (gdn-qkv (gpu-program-recur-gdn-qkv prog)) (gdn-ba (gpu-program-recur-gdn-ba prog))
                         (n-gdn   (vector-length gdn-qkv))
                         (ple-h4  (gpu-program-recur-ple-h4 prog)) (ple-k (gpu-program-recur-ple-k prog))
                         (ple-v   (gpu-program-recur-ple-v prog))
                         (rpairs  (if include-restore?
                                    (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                                      (if (null? xs) (reverse acc)
                                        (let ((e (car xs)))
                                          (if (and ro? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc))))))
                                    '()))
                         ;; Fused 1-CB open-span snapshot (`do-snap? = #t` with `ro? = #t`):
                         ;; verify left GDN `live` untouched at `pos0`, so prepending GDN `live -> snap`
                         ;; blits into the SAME coalesced `MTLBlitCommandEncoder` eliminates the separate
                         ;; pre-wave `gpu-prog-recur-snapshot!` Metal CB (`3 CB -> 2 CB`, `0-ULP` rewind!).
                         (spairs  (if do-snap?
                                    (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                                      (if (null? xs) (reverse acc)
                                        (let ((e (car xs)))
                                          (if (vector-ref e 2) (lp (cdr xs) (cons e acc)) (lp (cdr xs) acc)))))
                                    '()))
                         (p-cmp   (if cmp? (gpu-prog-resolve-pso! prog 1 "mg_compact_rows_by_plan" -1 0 0 0 0) -1))
                         (p-ple   (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0))
                         (p-conv   (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                         (p-l2     (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                         (p-b1     (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1" -1 0 0 0 0))
                         (p-narrow (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_narrow_b" -1 0 0 0 0))
                         (p-wide   (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0))
                         (tape     (make-u8vector (* (max 16 (+ (length rpairs) (length spairs) (* n-gdn 5) 16)) +dev-disp-bytes+) 0))
                         (nd 0) (gi 0) (pos-offs '())
                         (gdn-convs '()) (gdn-l2s '()) (gdn-recs '())
                         (hw (lambda (w) (if (= w #xFFFFFFFF) +dev-buf-dummy+ (bitwise-ior +dev-buf-weight+ w)))))
                    (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 1) (vector-ref e 0)) (set! nd (+ nd 1))) rpairs)
                    (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 0) (vector-ref e 1)) (set! nd (+ nd 1))) spairs)
                    (do ((i 0 (+ i 1))) ((= i nops))
                      (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
                        (cond
                          ((and (= k +mg-op-ple-gate-conv+) (>= ple-h4 0) (>= p-ple 0))
                           (%write-compute-rec! tape nd +dev-disp-tg+ p-ple (u32vector-ref op 26) 1 1 256 1 1
                             `((0 ,ple-h4) (1 ,ple-k) (2 ,ple-v) (3 ,(hw (u32vector-ref op 9))) (4 ,(hw (u32vector-ref op 10))) (5 ,(hw (u32vector-ref op 11))) (6 ,(hw (u32vector-ref op 12))) (7 ,(u32vector-ref op 4)))
                             `((8 ,(u32vector-ref op 25)) (9 ,pos0) (10 ,(u32vector-ref op 26)) (11 ,(u32vector-ref op 27)) (12 ,n-acc) (13 ,(u32vector-ref op 33)) (14 ,(u32vector-ref op 20))))
                           (tape-record-set-concurrent! tape nd #t)
                           (set! pos-offs (cons (+ (* nd +dev-disp-bytes+) 180) pos-offs)) (set! nd (+ nd 1)))
                          ((and (= k +mg-op-gdn-conv-silu+) (< gi n-gdn))
                           (set! gdn-convs (cons (cons gi op) gdn-convs)))
                          ((and (= k +mg-op-gdn-l2norm-qk+) (< gi n-gdn))
                           (set! gdn-l2s (cons (cons gi op) gdn-l2s)))
                          ((and (= k +mg-op-gdn-recurrence+) (< gi n-gdn))
                           (set! gdn-recs (cons (cons gi op) gdn-recs))
                           (set! gi (+ gi 1))))))
                    (let* ((recs-o (reverse gdn-recs))
                           (y-scr  (%ensure-recur-replay-y-scratch! prog recs-o n-acc)))
                      (set! nd (%emit-gdn-stage-batched-replay!
                                 tape nd (reverse gdn-convs) (reverse gdn-l2s) recs-o
                                 gdn-qkv gdn-ba plan-b n-acc cmp? p-cmp p-conv p-l2 p-b1 p-narrow p-wide hw y-scr)))
                    (let ((ent (vector tape nd pos-offs))) (hash-put! cache key ent) ent))))
            (tape (vector-ref entry 0)) (nd (vector-ref entry 1)))
       (when cmp? (gpu-prog-write-u8! prog plan-b 0 plan-u8-opt +emmu-kv-plan-bytes+))
       (for-each (lambda (off) (%put-u32! tape off pos0)) (vector-ref entry 2))
       (let* ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd))
              (rc (cond ((< tk 0) -3) (use-a? 0) (else (%sync-wait-release! prog tk)))))
         (when (= rc 0)
           (let ((ple (gpu-program-ple prog)) (wtoks (gpu-program-recur-wave-toks prog)))
             (when ple
               (do ((b 0 (+ b 1))) ((= b n-acc))
                 (set! (ple-host-state-x-tm2 ple) (ple-host-state-x-tm1 ple))
                 (set! (ple-host-state-x-tm1 ple) (s32vector-ref wtoks b)))))
           (set! (gpu-program-wave-gdn-readonly? prog) 0))
         (when (and use-a? (= rc 0) (>= tk 0)) (gpu-prog-record-pending-commit! prog tk))
         (if async? (values rc (if (and use-a? (= rc 0)) tk -1)) rc))))))

(def (gpu-prog-recur-replay! prog n-acc (plan-u8-opt #f) (needs-compact? #f))
  (%run-recur-replay-core! prog n-acc #f plan-u8-opt needs-compact?))
(def (gpu-prog-recur-restore-and-replay! prog n-acc)
  (%run-recur-replay-core! prog n-acc #t #f #f))

;; Single-CB fused tree/partial wave commit (`plan-buf-alt` async overlap when `async? = #t`).
(def (%commit-wave-1cb-core! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay?
                             save-snap-before-replay? async?)
  (gpu-prog-drain-pending-commit! prog)
  (%ensure-recur-scanned! prog)
  (let* ((do-cmp? (and needs-compact? plan-u8-opt (>= (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)))
         (do-rep? (and run-replay? (> n-acc 0) (pair? (gpu-program-recur-entries prog)))))
    (cond
      ((and (not do-cmp?) (not do-rep?)) (values 0 -1))
      ((not do-cmp?) (if async?
                       (%run-recur-replay-core! prog n-acc include-restore? #f #f save-snap-before-replay? #t)
                       (values (%run-recur-replay-core! prog n-acc include-restore? #f #f save-snap-before-replay? #f) -1)))
      ((not do-rep?) (%compact-emuu-kv-plan-core! prog plan-u8-opt 0 -1 async?))
      ((or (not (gpu-program-recur-inputs-saved? prog)) (> n-acc (gpu-program-recur-wave-B prog))) (values -4 -1))
      (else
       (when include-restore? (%ple-restore-host! prog))
       (let* ((ro-m     (gpu-program-wave-gdn-readonly? prog))
              (ro?      (and ro-m (not (equal? ro-m 0))))
              (do-snap? (and save-snap-before-replay? ro?))
              (pos0     (gpu-program-recur-snap-pos0 prog))
              (b0       (gpu-program-plan-buf prog)) (b1 (gpu-program-plan-buf-alt prog))
              (use-a?   (and async? (>= b1 0) (not (= b1 b0))))
              (plan-b   (if use-a? b1 (%active-plan-buf prog)))
              (comp?    (gpu-program-oopp-compacted? prog))
              (lkv      (gpu-program-layer-emuu-kv-pos prog))
              (alidx    (gpu-program-oopp-attn-lidx prog))
              (cache    (gpu-program-recur-tape-cache prog))
              (ckey     (if do-snap?
                          (list 'commit-1cb include-restore? ro? comp? n-acc plan-b #t)
                          (list 'commit-1cb include-restore? ro? comp? n-acc plan-b)))
              (hit      (hash-get cache ckey))
              (entry
                (or hit
                    (let* ((ops     (%ensure-ops-vec! prog)) (nops (vector-length ops))
                           (gdn-qkv (gpu-program-recur-gdn-qkv prog)) (gdn-ba (gpu-program-recur-gdn-ba prog))
                           (n-gdn   (vector-length gdn-qkv))
                           (ple-h4  (gpu-program-recur-ple-h4 prog)) (ple-k (gpu-program-recur-ple-k prog))
                           (ple-v   (gpu-program-recur-ple-v prog))
                           (rpairs  (if include-restore?
                                      (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                                        (if (null? xs) (reverse acc)
                                          (let ((e (car xs))) (if (and ro? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc))))))
                                      '()))
                           (spairs  (if do-snap?
                                      (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                                        (if (null? xs) (reverse acc)
                                          (let ((e (car xs))) (if (vector-ref e 2) (lp (cdr xs) (cons e acc)) (lp (cdr xs) acc)))))
                                      '()))
                           (p-kv    (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0))
                           (p-cmp   (gpu-prog-resolve-pso! prog 1 "mg_compact_rows_by_plan" -1 0 0 0 0))
                           (p-ple   (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0))
                           (p-conv   (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                           (p-l2     (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                           (p-b1     (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1" -1 0 0 0 0))
                           (p-narrow (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_narrow_b" -1 0 0 0 0))
                           (p-wide   (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0))
                           (tape     (make-u8vector (* (+ (length rpairs) (length spairs) (* n-gdn 5) 64) +dev-disp-bytes+) 0))
                           (nd 0) (gi 0) (qkv-i 0)
                           (pos-offs '()) (pov-offs '())
                           (gdn-convs '()) (gdn-l2s '()) (gdn-recs '())
                           (hw (lambda (w) (if (= w #xFFFFFFFF) +dev-buf-dummy+ (bitwise-ior +dev-buf-weight+ w)))))
                      (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 1) (vector-ref e 0)) (set! nd (+ nd 1))) rpairs)
                      (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 0) (vector-ref e 1)) (set! nd (+ nd 1))) spairs)
                      (do ((i 0 (+ i 1))) ((= i nops))
                        (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
                          (cond
                            ((and (= k +mg-op-ple-gate-conv+) (>= ple-h4 0) (>= p-ple 0))
                             (let* ((H (u32vector-ref op 25)) (ns (u32vector-ref op 26)) (CH (* ns H)))
                               (when (>= p-cmp 0)
                                 (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp CH 1 1 256 1 1 `((0 ,ple-h4) (1 ,plan-b)) `((2 ,CH)))
                                 (tape-record-set-concurrent! tape nd #t) (set! nd (+ nd 1))
                                 (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp CH 1 1 256 1 1 `((0 ,ple-k)  (1 ,plan-b)) `((2 ,CH)))
                                 (tape-record-set-concurrent! tape nd #t) (set! nd (+ nd 1))
                                 (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp H  1 1 256 1 1 `((0 ,ple-v)  (1 ,plan-b)) `((2 ,H)))
                                 (tape-record-set-concurrent! tape nd #t) (set! nd (+ nd 1))
                                 (pack-gpu-barrier-256b! tape nd) (set! nd (+ nd 1)))
                               (%write-compute-rec! tape nd +dev-disp-tg+ p-ple ns 1 1 256 1 1
                                 `((0 ,ple-h4) (1 ,ple-k) (2 ,ple-v) (3 ,(hw (u32vector-ref op 9))) (4 ,(hw (u32vector-ref op 10))) (5 ,(hw (u32vector-ref op 11))) (6 ,(hw (u32vector-ref op 12))) (7 ,(u32vector-ref op 4)))
                                 `((8 ,H) (9 ,pos0) (10 ,ns) (11 ,(u32vector-ref op 27)) (12 ,n-acc) (13 ,(u32vector-ref op 33)) (14 ,(u32vector-ref op 20))))
                               (tape-record-set-concurrent! tape nd #t)
                               (set! pos-offs (cons (+ (* nd +dev-disp-bytes+) 180) pos-offs))
                               (set! nd (+ nd 1))))
                            ((and (= k +mg-op-qkv-prep+) (>= p-kv 0))
                             (let* ((stride (* (u32vector-ref op 26) (u32vector-ref op 27)))
                                    (pov (if (and comp? (< qkv-i (vector-length alidx))) (u32vector-ref lkv (vector-ref alidx qkv-i)) #xFFFFFFFF)))
                               (%write-compute-rec! tape nd +dev-disp-threads+ p-kv stride 1 1 256 1 1
                                 `((0 ,(u32vector-ref op 4)) (1 ,(u32vector-ref op 5)) (2 ,plan-b))
                                 `((3 ,stride) (4 ,(u32vector-ref op 29)) (5 ,pov)))
                               ;; Disjoint `(kv-k, kv-v)` per attention layer -> concurrent with
                               ;; all other KV layers AND Stage-1 GDN row compacts (0 extra encoder switches!).
                               (tape-record-set-concurrent! tape nd #t)
                               (when (and comp? (< qkv-i (vector-length alidx)))
                                 (set! pov-offs (cons (cons (+ (* nd +dev-disp-bytes+) 184) (vector-ref alidx qkv-i)) pov-offs)))
                               (set! qkv-i (+ qkv-i 1)) (set! nd (+ nd 1))))
                            ((and (= k +mg-op-gdn-conv-silu+) (< gi n-gdn))
                             (set! gdn-convs (cons (cons gi op) gdn-convs)))
                            ((and (= k +mg-op-gdn-l2norm-qk+) (< gi n-gdn))
                             (set! gdn-l2s (cons (cons gi op) gdn-l2s)))
                            ((and (= k +mg-op-gdn-recurrence+) (< gi n-gdn))
                             (set! gdn-recs (cons (cons gi op) gdn-recs))
                             (set! gi (+ gi 1))))))
                      (let* ((recs-o (reverse gdn-recs))
                             (y-scr  (%ensure-recur-replay-y-scratch! prog recs-o n-acc)))
                        (set! nd (%emit-gdn-stage-batched-replay!
                                   tape nd (reverse gdn-convs) (reverse gdn-l2s) recs-o
                                   gdn-qkv gdn-ba plan-b n-acc #t p-cmp p-conv p-l2 p-b1 p-narrow p-wide hw y-scr)))
                      (let ((ent (vector tape nd pos-offs pov-offs)))
                        (hash-put! cache ckey ent)
                        ent))))
              (tape (vector-ref entry 0))
              (nd   (vector-ref entry 1)))
         (unless use-a? (set! (gpu-program-last-plan-linear? prog) #f))
         (let ((sp0 (%get-u32-le plan-u8-opt +emmu-kv-off-spine-pos0+)))
           (if (or comp? (<= sp0 0))
             (gpu-prog-invalidate-emuu-kv-from! prog 0)
             (gpu-prog-invalidate-emuu-kv-from! prog sp0)))
         (gpu-prog-write-u8! prog plan-b 0 plan-u8-opt +emmu-kv-plan-bytes+)
         (for-each (lambda (off) (%put-u32! tape off pos0)) (vector-ref entry 2))
         (for-each (lambda (pr) (%put-u32! tape (car pr) (u32vector-ref lkv (cdr pr)))) (vector-ref entry 3))
         (let* ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd))
                (rc (cond ((< tk 0) -3) (use-a? 0) (else (%sync-wait-release! prog tk)))))
           (when (= rc 0)
             (let ((ple (gpu-program-ple prog)) (wtoks (gpu-program-recur-wave-toks prog)))
               (when ple
                 (do ((b 0 (+ b 1))) ((= b n-acc))
                   (let* ((src-i (%get-u32-le plan-u8-opt (+ +emmu-kv-off-acc+ (* b 4))))
                          (idx   (if (and (>= src-i 0) (< src-i (s32vector-length wtoks))) src-i b)))
                     (set! (ple-host-state-x-tm2 ple) (ple-host-state-x-tm1 ple))
                     (set! (ple-host-state-x-tm1 ple) (s32vector-ref wtoks idx))))))
             (set! (gpu-program-wave-gdn-readonly? prog) 0))
           (when (and use-a? (= rc 0) (>= tk 0)) (gpu-prog-record-pending-commit! prog tk))
           (values rc (if (and use-a? (= rc 0)) tk -1))))))))

(def (gpu-prog-commit-wave-1cb! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay?
                                (save-snap-before-replay? #f))
  (let-values (((rc _tk) (%commit-wave-1cb-core! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay? save-snap-before-replay? #f)))
    rc))

(def (gpu-prog-commit-wave-1cb-async! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay?
                                      (save-snap-before-replay? #f))
  (%commit-wave-1cb-core! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay? save-snap-before-replay? #t))
