;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Batch/Decode Contexts, Zero-Allocation Wave Scratch & Zero-Mutex SMP Pool (`batch-smp-pool.ss`).
(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor metal-resident-matvec-batch!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops matvec-offset-batch-f32! matvec-rows-offset-batch-f32! row-block-shard-bounds)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join! host-thread-current host-thread-send host-thread-receive hermetic-virtual-thread?))

(export (struct-out batch-row)
        (struct-out batch-smp-worker-scratch)
        (struct-out batch-wave-scratch)
        (struct-out batch-smp-pool)
        (struct-out batch-context)
        (struct-out decode-context)
        batch-smp-pool-destroy!
        batch-smp-scratch-reuse-hits
        batch-ensure-wave-scratch!
        batch-ensure-smp-pool!
        batch-pool-dispatch!
        batch-dispatch-row-block-matvec!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Typed Batch, Decode & Reusable SMP Pool Records ──────────────────────────

(defstruct batch-row
  (seq pos tok mask want-logits read-only? l0-key l0-fwht-lanes)
  transparent: #t
  final: #t)

(defstruct batch-smp-worker-scratch
  (cap-m cap-hdim cap-moed cap-shd
   gxbs gouts gate-v up-v act-v svx
   sh-g sh-u sh-a sh-o row-sc mv-cell seal-u32)
  transparent: #t
  final: #t)

(defstruct batch-wave-scratch
  (cap-m cap-hdim cap-nexp cap-moed cap-topk cap-ffnd cap-vsz cap-qdim cap-kvdim
   xb-v xb2-v rlog-v rscr-v gate-v up-v act-v gxbs gouts
   ff-gate-v ff-up-v ff-act-v ff-out-v lm-logits-v lm-outs-v
   q-v k-v v-v attn-o-v
   row-chosen row-wsum row-pinned row-banks row-eouts row-eout-bufs
   serial-row-sc serial-mv-cell serial-seal-u32 serial-svx grp-buf)
  transparent: #t
  final: #t)

(defstruct batch-smp-pool
  (workers helpers scratches main-scratch epoch spawns dispatches cursor pkt)
  transparent: #t
  final: #t)

(defstruct batch-context
  (model max-batch max-seq tpb rows count results logits-rows logits-fnv64
   hidden-rows step-entropy-mbits lm-head-skips causal-chunk-waves
   spec-op-dispatches looped-prelude-skips
   l0-short-circuits sf-leader-waves sf-coalesced-followers
   layer-major-waves prewave-syncs
   smp-workers smp-parallel-waves smp-pool smp-total-spawns smp-total-dispatches
   wave-scratch
   tape-sink tape-receipts
   slice-start slice-end slice-flags
   ssm-ring ssm-ring-cap ssm-capture?)
  transparent: #t
  final: #t)

(defstruct decode-context
  (model max-seq-len)
  transparent: #t
  final: #t)

;; ── Reusable Wave-Scoped Zero-Mutex `HostThreadCap.` SMP Worker Pool ─────────

(def (%make-worker-scratch (m : :fixnum) (hdim : :fixnum) (moed : :fixnum) (shd : :fixnum))
  (let* ((cm (fxmax 1 m)) (ch (fxmax 1 hdim)) (cd (fxmax 1 moed)) (cs (fxmax 1 shd))
         (gv (make-vector cm #f)) (uv (make-vector cm #f)) (av (make-vector cm #f)))
    (let lp ((j 0))
      (when (fx< j cm)
        (vector-set! gv j (make-f32vector cd 0.0))
        (vector-set! uv j (make-f32vector cd 0.0))
        (vector-set! av j (make-f32vector cd 0.0))
        (lp (fx+ j 1))))
    (make-batch-smp-worker-scratch
      cm ch cd cs
      (make-vector cm #f) (make-vector cm #f) gv uv av (make-f32vector (fxmax 16 (fx* cm 4)) 0.0)
      (make-f32vector cs 0.0) (make-f32vector cs 0.0)
      (make-f32vector cs 0.0) (make-f32vector ch 0.0)
      (make-empty-forward-row-scratch)
      (make-f64vector 25 0.0)
      (make-u32vector 256 0))))

(def (%ensure-worker-scratch! sc (m : :fixnum) (hdim : :fixnum) (moed : :fixnum) (shd : :fixnum))
  (using (s sc :- batch-smp-worker-scratch)
    (when (or (fx< s.cap-m m) (fx< s.cap-moed moed))
      (let* ((nm (fxmax m s.cap-m)) (nd (fxmax 1 (fxmax moed s.cap-moed)))
             (gv (make-vector nm #f)) (uv (make-vector nm #f)) (av (make-vector nm #f)))
        (let lp ((j 0))
          (when (fx< j nm)
            (vector-set! gv j (make-f32vector nd 0.0))
            (vector-set! uv j (make-f32vector nd 0.0))
            (vector-set! av j (make-f32vector nd 0.0))
            (lp (fx+ j 1))))
        (set! s.cap-m nm) (set! s.cap-moed nd)
        (set! s.gxbs (make-vector nm #f)) (set! s.gouts (make-vector nm #f))
        (set! s.gate-v gv) (set! s.up-v uv) (set! s.act-v av)
        (when (fx< (f32vector-length s.svx) (fx* nm 4))
          (set! s.svx (make-f32vector (fxmax 16 (fx* nm 4)) 0.0)))))
    (when (fx< s.cap-hdim hdim)
      (set! s.cap-hdim hdim)
      (set! s.sh-o (make-f32vector hdim 0.0)))
    (when (fx< s.cap-shd shd)
      (set! s.cap-shd shd)
      (set! s.sh-g (make-f32vector shd 0.0))
      (set! s.sh-u (make-f32vector shd 0.0))
      (set! s.sh-a (make-f32vector shd 0.0))))
  sc)

(def (%smp-worker-loop scratch)
  (let lp ()
    (let ((msg (host-thread-receive)))
      (unless (eq? msg 'shutdown)
        (let ((epoch  (vector-ref msg 0))
              (cursor (vector-ref msg 1))
              (n      (vector-ref msg 2))
              (fn     (vector-ref msg 3))
              (reply  (vector-ref msg 4))
              (err    #f))
          (try
            (let claim ()
              (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
                (when (fx< idx n)
                  (fn idx scratch)
                  (claim))))
            (catch (e) (set! err e)))
          (host-thread-send reply (cons epoch err))
          (lp))))))

(def (batch-smp-pool-destroy! bc)
  (when (batch-context? bc)
    (let ((pool (batch-context-smp-pool bc)))
      (when (batch-smp-pool? pool)
        (set! (batch-context-smp-pool bc) #f)
        (let* ((hs (batch-smp-pool-helpers pool))
               (nh (vector-length hs)))
          (let slp ((i 0))
            (when (fx< i nh)
              (let ((th (vector-ref hs i)))
                (when th (host-thread-send th 'shutdown)))
              (slp (fx+ i 1))))
          (let jlp ((i 0))
            (when (fx< i nh)
              (let ((th (vector-ref hs i)))
                (when th (host-thread-join! th)))
              (jlp (fx+ i 1))))))))
  (void))

(def (%make-grp-buf (nm : :fixnum) (nk : :fixnum))
  (let* ((mg   (fxmax 1 (fx* nm (fxmax 1 nk))))
         (rs   (make-s32vector (fx* mg nm) 0))
         (os   (make-vector (fx* mg nm) #f))
         (ds   (make-vector mg #f))
         (jobs (make-vector mg #f)))
    (let lp ((g 0))
      (when (fx< g mg)
        (vector-set! ds g (vector rs os (fx* g nm)))
        (vector-set! jobs g (make-vector 7 #f))
        (lp (fx+ g 1))))
    (vector (make-vector nm 0) (make-vector mg #f) (make-vector mg #f) (make-vector mg #f)
            (make-s32vector mg 0) (make-s32vector mg 0) rs os ds
            (make-vector mg #f) jobs (make-s32vector mg 0) (make-vector mg #f)
            (make-s32vector mg 0) (make-s32vector mg 0) (make-vector mg #f))))

(def (batch-ensure-wave-scratch! bc (m : :fixnum) (hdim : :fixnum) (nexp : :fixnum)
                                 (moed : :fixnum) (topk : :fixnum)
                                 (ffnd : :fixnum := 0) (vsz : :fixnum := 0)
                                 (qdim : :fixnum := 0) (kvdim : :fixnum := 0))
  (let* ((cm (fxmax 1 m)) (ch (fxmax 1 hdim))
         (cn (fxmax 0 nexp)) (cd (fxmax 0 moed)) (ck (fxmax 1 (fxmax topk cn)))
         (cf (fxmax 0 ffnd)) (cv (fxmax 0 vsz))
         (cq (fxmax 0 qdim)) (ckv (fxmax 0 kvdim))
         (cur (batch-context-wave-scratch bc)))
    (if (and (batch-wave-scratch? cur)
             (fx>= (batch-wave-scratch-cap-m cur) cm)
             (fx>= (batch-wave-scratch-cap-hdim cur) ch)
             (fx>= (batch-wave-scratch-cap-nexp cur) cn)
             (fx>= (batch-wave-scratch-cap-moed cur) cd)
             (fx>= (batch-wave-scratch-cap-topk cur) ck)
             (fx>= (batch-wave-scratch-cap-ffnd cur) cf)
             (fx>= (batch-wave-scratch-cap-vsz cur) cv)
             (fx>= (batch-wave-scratch-cap-qdim cur) cq)
             (fx>= (batch-wave-scratch-cap-kvdim cur) ckv))
      cur
      (let* ((nm (if (batch-wave-scratch? cur) (fxmax cm (batch-wave-scratch-cap-m cur)) cm))
             (nh (if (batch-wave-scratch? cur) (fxmax ch (batch-wave-scratch-cap-hdim cur)) ch))
             (nn (if (batch-wave-scratch? cur) (fxmax cn (batch-wave-scratch-cap-nexp cur)) cn))
             (nd (if (batch-wave-scratch? cur) (fxmax cd (batch-wave-scratch-cap-moed cur)) cd))
             (nk (if (batch-wave-scratch? cur) (fxmax ck (batch-wave-scratch-cap-topk cur)) ck))
             (nf (if (batch-wave-scratch? cur) (fxmax cf (batch-wave-scratch-cap-ffnd cur)) cf))
             (nv (if (batch-wave-scratch? cur) (fxmax cv (batch-wave-scratch-cap-vsz cur)) cv))
             (nq (if (batch-wave-scratch? cur) (fxmax cq (batch-wave-scratch-cap-qdim cur)) cq))
             (nkv (if (batch-wave-scratch? cur) (fxmax ckv (batch-wave-scratch-cap-kvdim cur)) ckv))
             (xb-v   (make-vector nm #f)) (xb2-v  (make-vector nm #f))
             (rlog-v (and (fx> nn 0) (make-vector nm #f)))
             (rscr-v (and (fx> nn 0) (make-vector nm #f)))
             (gate-v (and (fx> nn 0) (make-vector nm #f)))
             (up-v   (and (fx> nn 0) (make-vector nm #f)))
             (act-v  (and (fx> nn 0) (make-vector nm #f)))
             (gxbs   (and (fx> nn 0) (make-vector nm #f)))
             (gouts  (and (fx> nn 0) (make-vector nm #f)))
             (ff-gv  (and (fx> nf 0) (make-vector nm #f)))
             (ff-uv  (and (fx> nf 0) (make-vector nm #f)))
             (ff-av  (and (fx> nf 0) (make-vector nm #f)))
             (ff-ov  (and (fx> nf 0) (make-vector nm #f)))
             (lm-lv  (and (fx> nv 0) (make-vector nm #f)))
             (lm-ov  (and (fx> nv 0) (make-vector nm #f)))
             (q-v    (and (fx> nq 0) (make-vector nm #f)))
             (k-v    (and (fx> nkv 0) (make-vector nm #f)))
             (v-v    (and (fx> nkv 0) (make-vector nm #f)))
             (ao-v   (and (fx> nq 0) (make-vector nm #f)))
             (rebufs (and (fx> nn 0) (make-vector nm #f)))
             (rsc    (if (batch-wave-scratch? cur)
                       (batch-wave-scratch-serial-row-sc cur)
                       (make-empty-forward-row-scratch)))
             (scell  (if (batch-wave-scratch? cur)
                       (batch-wave-scratch-serial-mv-cell cur)
                       (make-f64vector 25 0.0)))
             (su32   (if (batch-wave-scratch? cur)
                       (batch-wave-scratch-serial-seal-u32 cur)
                       (make-u32vector 256 0)))
             (ssvx   (if (and (batch-wave-scratch? cur)
                              (fx>= (f32vector-length (batch-wave-scratch-serial-svx cur)) (fxmax 16 (fx* nm 4))))
                       (batch-wave-scratch-serial-svx cur)
                       (make-f32vector (fxmax 16 (fx* nm 4)) 0.0))))
        (let lp ((p 0))
          (when (fx< p nm)
            (vector-set! xb-v p (make-f32vector nh 0.0))
            (vector-set! xb2-v p (make-f32vector nh 0.0))
            (when (fx> nn 0)
              (vector-set! rlog-v p (make-f32vector nn 0.0))
              (vector-set! rscr-v p (make-f32vector nn 0.0))
              (vector-set! gate-v p (make-f32vector (fxmax 1 nd) 0.0))
              (vector-set! up-v   p (make-f32vector (fxmax 1 nd) 0.0))
              (vector-set! act-v  p (make-f32vector (fxmax 1 nd) 0.0))
              (let ((eb (make-vector nk #f)))
                (let klp ((k 0))
                  (when (fx< k nk)
                    (vector-set! eb k (make-f32vector nh 0.0))
                    (klp (fx+ k 1))))
                (vector-set! rebufs p eb)))
            (when (fx> nf 0)
              (vector-set! ff-gv p (make-f32vector nf 0.0))
              (vector-set! ff-uv p (make-f32vector nf 0.0))
              (vector-set! ff-av p (make-f32vector nf 0.0))
              (vector-set! ff-ov p (make-f32vector nh 0.0)))
            (when (fx> nv 0)
              (vector-set! lm-lv p (make-f32vector nv 0.0)))
            (when (fx> nq 0)
              (vector-set! q-v  p (make-f32vector nq 0.0))
              (vector-set! ao-v p (make-f32vector nq 0.0)))
            (when (fx> nkv 0)
              (vector-set! k-v p (make-f32vector nkv 0.0))
              (vector-set! v-v p (make-f32vector nkv 0.0)))
            (lp (fx+ p 1))))
        (let ((ws (make-batch-wave-scratch
                    nm nh nn nd nk nf nv nq nkv
                    xb-v xb2-v rlog-v rscr-v gate-v up-v act-v gxbs gouts
                    ff-gv ff-uv ff-av ff-ov lm-lv lm-ov
                    q-v k-v v-v ao-v
                    (make-vector nm '()) (make-f64vector nm 1.0)
                    (make-vector nm '()) (make-vector nm #f)
                    (make-vector nm #f) rebufs rsc scell su32 ssvx (%make-grp-buf nm nk))))
          (set! (batch-context-wave-scratch bc) ws)
          ws)))))

(def (batch-smp-scratch-reuse-hits bc)
  (if (not (batch-context? bc))
    0
    (let* ((ws (batch-context-wave-scratch bc))
           (s0 (if (batch-wave-scratch? ws)
                 (forward-row-scratch-reuse-hits (batch-wave-scratch-serial-row-sc ws))
                 0))
           (pl (batch-context-smp-pool bc)))
      (if (not (batch-smp-pool? pl))
        s0
        (let* ((ms  (batch-smp-worker-scratch-row-sc (batch-smp-pool-main-scratch pl)))
               (scv (batch-smp-pool-scratches pl))
               (nh  (vector-length scv)))
          (let lp ((i 0) (acc (fx+ s0 (forward-row-scratch-reuse-hits ms))))
            (if (fx>= i nh)
              acc
              (lp (fx+ i 1)
                  (fx+ acc (forward-row-scratch-reuse-hits
                             (batch-smp-worker-scratch-row-sc (vector-ref scv i))))))))))))

(def (batch-ensure-smp-pool! bc (eff-w : :fixnum) (m : :fixnum) (hdim : :fixnum) (moed : :fixnum) (shd : :fixnum))
  (if (or (fx<= eff-w 1) (hermetic-virtual-thread? (host-thread-current)))
    #f
    (let ((cur (batch-context-smp-pool bc)))
      (if (and (batch-smp-pool? cur) (fx= (batch-smp-pool-workers cur) eff-w))
        (begin
          (%ensure-worker-scratch! (batch-smp-pool-main-scratch cur) m hdim moed shd)
          (let ((scv (batch-smp-pool-scratches cur))
                (nh  (vector-length (batch-smp-pool-scratches cur))))
            (let lp ((i 0))
              (when (fx< i nh)
                (%ensure-worker-scratch! (vector-ref scv i) m hdim moed shd)
                (lp (fx+ i 1)))))
          cur)
        (begin
          (batch-smp-pool-destroy! bc)
          (let* ((nh     (fx- eff-w 1))
                 (hs     (make-vector nh #f))
                 (scv    (make-vector nh #f))
                 (main-s (%make-worker-scratch m hdim moed shd)))
            (let lp ((i 0))
              (when (fx< i nh)
                (let ((sc (%make-worker-scratch m hdim moed shd)))
                  (vector-set! scv i sc)
                  (vector-set! hs i
                    (host-thread-spawn/name
                      (string->symbol (string-append "edvm-smp-pool-" (number->string i)))
                      (lambda () (%smp-worker-loop sc)))))
                (lp (fx+ i 1))))
            (let ((pool (make-batch-smp-pool eff-w hs scv main-s 0 nh 0 (make-atomic-fxbox 0) (make-vector 5 #f))))
              (set! (batch-context-smp-pool bc) pool)
              (set! (batch-context-smp-total-spawns bc)
                    (fx+ (batch-context-smp-total-spawns bc) nh))
              pool)))))))

;; Dispatch `[0 .. n-1]` across Main (Worker 0) + `min(workers-1, n-1)` reusable helpers.
(def (batch-pool-dispatch! bc pool (n : :fixnum) fn)
  (cond
    ((fx<= n 0) (void))
    ((or (not (batch-smp-pool? pool)) (fx<= n 1) (fx<= (batch-smp-pool-workers pool) 1))
     (let ((sc (and (batch-smp-pool? pool) (batch-smp-pool-main-scratch pool))))
       (let lp ((i 0))
         (when (fx< i n) (fn i sc) (lp (fx+ i 1))))))
    (else
     (using (p pool :- batch-smp-pool)
       (let* ((epoch  (fx+ p.epoch 1))
              (nh     (vector-length p.helpers))
              (k      (fxmin nh (fx- n 1)))
              (cursor p.cursor)
              (me     (host-thread-current))
              (pkt    p.pkt)
              (merr   #f)
              (werr   #f))
         (atomic-fxbox-set! cursor 0 (memory-order release))
         (##vector-set! pkt 0 epoch) (##vector-set! pkt 1 cursor)
         (##vector-set! pkt 2 n) (##vector-set! pkt 3 fn) (##vector-set! pkt 4 me)
         (set! p.epoch epoch)
         (set! p.dispatches (fx+ p.dispatches 1))
         (set! (batch-context-smp-total-dispatches bc)
               (fx+ (batch-context-smp-total-dispatches bc) 1))
         (let slp ((w 0))
           (when (fx< w k)
             (host-thread-send (vector-ref p.helpers w) pkt)
             (slp (fx+ w 1))))
         (try
           (let claim ()
             (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
               (when (fx< idx n)
                 (fn idx p.main-scratch)
                 (claim))))
           (catch (e) (set! merr e)))
         (let rlp ((got 0))
           (when (fx< got k)
             (let ((rep (host-thread-receive)))
               (if (and (pair? rep) (fx= (car rep) epoch))
                 (begin
                   (when (and (not werr) (cdr rep)) (set! werr (cdr rep)))
                   (rlp (fx+ got 1)))
                 (rlp got)))))
         (when merr (raise merr))
         (when werr (raise werr)))))))

;; Cache-line-aligned (`64B` = `16` `f32`) disjoint output-row-block SMP batch matvec:
;; each worker reads its disjoint output-row slice of `w` ONCE across all `m` batch inputs.
(def (batch-dispatch-row-block-matvec! bc pool eff-w w w-off xbs-vec outs-vec m rows cols ser-cell)
  (unless (metal-resident-matvec-batch! w w-off xbs-vec outs-vec m rows cols)
    (if (and (batch-smp-pool? pool) (fx>= eff-w 2) (fx>= rows 32) (>= (* rows cols m) 131072))
      (let ((n-shards (fxmin eff-w rows)))
        (batch-pool-dispatch! bc pool n-shards
          (lambda (k sc)
            (let-values (((lo hi) (row-block-shard-bounds rows n-shards k)))
              (when (fx< lo hi)
                (let ((cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-cell)))
                  (matvec-rows-offset-batch-f32! w w-off xbs-vec outs-vec m cols lo hi cell)))))))
      (matvec-offset-batch-f32! w w-off xbs-vec outs-vec m rows cols ser-cell))))
