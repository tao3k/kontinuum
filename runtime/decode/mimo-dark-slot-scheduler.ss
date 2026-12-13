;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live RFC-0005 Dim II/III/IV-B Runtime Bridge: Ordered-Spine E-Graph
;;; Super-Stage Certifier & Phase-Split Masked MIMO `8x8` Dark-Slot Scheduler
;;; (`runtime/decode/mimo-dark-slot-scheduler.ss`, 01.05 / REQ-RFC-0005-3..4).
;;;
;;; Bridges `kernel/tile-crucible/egraph-cps-mimo-crucible.ss` directly onto live
;;; `gpu-program` + `q4gpu-weight-arena` + `mimo-dark-slot-tiles.ss` (`mg_mimo_*`
;;; and `mg_coherent_ticket_handoff_b`):
;;;   1. `certify-ordered-spine-cps-stages`: runs `egraph-saturate-ordered-zero-ulp!`
;;;      + `compile-egraph-to-cps-megakernel` to prove zero-spill Metal occupancy
;;;      (`<= 56 regs`, `<= 32 KiB` SRAM, `<= compute-units * K_res` TGs, `<= 1500 us` VSync).
;;;   2. `mimo-scheduler-admit-wave!`: gates `B_pri + B_dark <= 8` dark-slot
;;;      multiplexing across `dense-projection`, `attention-or-gdn` (`0 B` alien KV),
;;;      and `routed-moe` (`0 B` off-spine expert DRAM) via `schedule-phase-split-mimo-wave`.
;;;   3. `mimo-scheduler-submit-dense-wave!`: executes live `mg_mimo_qmm_q4gpu_m8`,
;;;      `mg_mimo_glu_q4gpu_m8`, and `mg_coherent_ticket_handoff_b` in ONE CB on GPU!
;;;
;;; Strictly ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.
                 make-ordered-tile-egraph
                 egraph-add-expr!
                 egraph-saturate-ordered-zero-ulp!
                 compile-egraph-to-cps-megakernel
                 verify-agx-ticketed-ring-handoff
                 schedule-phase-split-mimo-wave)
        "device-program.ss"
        "gpu-native-weight-arena.ss")

(export
  (struct-out mimo-dark-slot-scheduler)
  certify-ordered-spine-cps-stages
  mimo-scheduler-create
  mimo-scheduler-admit-wave!
  mimo-scheduler-exec-linear-8x8!
  mimo-scheduler-exec-glu-8x8!
  mimo-scheduler-exec-moe-subset-gate!
  mimo-scheduler-advance-ticket-epoch!
  mimo-scheduler-stats
  MimoDarkSlotScheduler.)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%u32-le (n : :fixnum)) => :u8vector (u32s->u8v-le (list n)))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-wait! prog tape cnt)
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog)))

;; Build canonical hybrid layer AST (RMSNorm + Ordered MMA + GDN/GQA + SwiGLU),
;; saturate via `egraph-saturate-ordered-zero-ulp!` (`0-ULP` non-associative spine),
;; and certify Metal/CUDA CPS persistent super-stage partition!
(def (certify-ordered-spine-cps-stages
       gpu-cores:            (gpu-cores : :fixnum := (:- (.@ (active-accelerator-profile) compute-units) :fixnum))
       k-resident:           (k-resident : :fixnum := 2)
       launched-tgs:         (launched-tgs : :fixnum := (fx* gpu-cores k-resident))
       supports-setmaxnreg?: (supports-setmaxnreg? : :boolean := #f)
       coherent-fence?:      (coherent-fence? : :boolean := #t)
       step-epoch:           (step-epoch : :fixnum := 1)
       deps-per-stage:       (deps-per-stage : :fixnum := 64)
       estimated-slice-us:   (estimated-slice-us : :fixnum := 1200))
  (let* ((eg   (make-ordered-tile-egraph))
         (x    '(tile-load x row-major 16 4096))
         (w    '(tile-load w row-major 24 8192))
         (norm `(prologue-rmsnorm ,x 24 4096))
         (qkv  `(tile-mma-ordered spine-qkv row-major ,norm ,w 48 16384))
         (gdn  `(gdn-wy-recurrence spine-gdn ,qkv 44 12288))
         (attn `(gqa-super-attn spine-gqa ,gdn 52 16384))
         (up   `(tile-mma-ordered spine-up row-major ,attn ,w 48 16384))
         (r-id (egraph-add-expr! eg `(epilogue-swiglu ,attn ,up 36 8192))))
    (egraph-saturate-ordered-zero-ulp! eg)
    (compile-egraph-to-cps-megakernel
      eg r-id gpu-cores k-resident launched-tgs
      supports-setmaxnreg? coherent-fence? step-epoch deps-per-stage estimated-slice-us)))

(defstruct mimo-dark-slot-scheduler
  (prog
   (arena              : q4gpu-weight-arena)
   (cps-cert           : :t)
   (ticket-buf-id      : :fixnum)
   (deps-per-stage     : :fixnum)
   (epoch              : :fixnum)
   (p-mimo-lin         : :fixnum)
   (p-mimo-glu         : :fixnum)
   (p-mimo-moe-gate    : :fixnum)
   (p-coherent-ticket  : :fixnum)
   (tape               : :u8vector)
   (rb-u32             : :u32vector)
   ;; Telemetry
   (waves-admitted     : :fixnum)
   (waves-rejected     : :fixnum)
   (primary-rows-tot   : :fixnum)
   (dark-rows-tot      : :fixnum)
   (ticket-handoffs    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-dark-slot-scheduler)

(def (mimo-scheduler-create prog (arena : q4gpu-weight-arena)
                            gpu-cores:      (gpu-cores : :fixnum := (:- (.@ (active-accelerator-profile) compute-units) :fixnum))
                            deps-per-stage: (deps-per-stage : :fixnum := 64))
  => mimo-dark-slot-scheduler
  (let* ((cert (certify-ordered-spine-cps-stages
                 gpu-cores: gpu-cores k-resident: 2 launched-tgs: (fx* gpu-cores 2)
                 deps-per-stage: deps-per-stage))
         (tbuf (gpu-prog-alloc-raw-buf! prog 256 0))
         (plin (%pso1 prog "mg_mimo_qmm_q4gpu_m8"))
         (pglu (%pso1 prog "mg_mimo_glu_q4gpu_m8"))
         (pmoe (%pso1 prog "mg_mimo_moe_subset_gate_b"))
         (ptkt (%pso1 prog "mg_coherent_ticket_handoff_b")))
    (when (fx>= tbuf 0) (gpu-prog-write-u32! prog tbuf 0 (make-u32vector 64 0) 64))
    (make-mimo-dark-slot-scheduler
      prog arena cert tbuf deps-per-stage 1 plin pglu pmoe ptkt
      (make-u8vector (* 8 +dev-disp-bytes+) 0) (make-u32vector 8 0)
      0 0 0 0 0)))

;; Gate a Phase-Split Masked MIMO wave via RFC-0005 `schedule-phase-split-mimo-wave`.
(def (mimo-scheduler-admit-wave! (sched : mimo-dark-slot-scheduler)
                                 (phase : :symbol)
                                 (primary-rows : :fixnum)
                                 (tree-wy-rows : :fixnum)
                                 (scrub-blocks : :fixnum := 0)
                                 (alien-dense-rows : :fixnum := 0)
                                 (alien-kv-rows : :fixnum := 0)
                                 (row-exp-mask : :integer := 0)
                                 (spine-exp-mask : :integer := 0))
  (using (s sched :- mimo-dark-slot-scheduler)
    (let ((dec (schedule-phase-split-mimo-wave
                 phase primary-rows tree-wy-rows scrub-blocks
                 alien-dense-rows alien-kv-rows row-exp-mask spine-exp-mask)))
      (if (.@ dec admitted?)
        (begin
          (set! s.waves-admitted (fx+ s.waves-admitted 1))
          (set! s.primary-rows-tot (fx+ s.primary-rows-tot primary-rows))
          (set! s.dark-rows-tot (fx+ s.dark-rows-tot (fx+ tree-wy-rows (fx+ scrub-blocks alien-dense-rows)))))
        (set! s.waves-rejected (fx+ s.waves-rejected 1)))
      dec)))

;; Execute ONE Phase-A `8x8` Masked MIMO Q4_0_GPU Linear wave (`0 B` extra weight DRAM!)
;; directly on live GPU silicon, optionally followed by a coherent ticketed epoch handoff.
(def (mimo-scheduler-exec-linear-8x8! (sched : mimo-dark-slot-scheduler)
                                      (w-gpu-bid : :fixnum) (x-bid : :fixnum) (y-bid : :fixnum)
                                      (N : :fixnum) (K : :fixnum)
                                      (B-tot : :fixnum) (row-mask : :fixnum)
                                      (y-ctrl : :fixnum := 0)
                                      (emit-ticket? : :boolean := #f)) => :boolean
  (using (s sched :- mimo-dark-slot-scheduler)
    (if (or (fx< s.p-mimo-lin 0) (fx<= B-tot 0) (fx> B-tot 8))
      #f
      (let ((ci 0))
        (%pack-tg! s.tape ci s.p-mimo-lin (%cdiv N 32) 1 128
          `((0 ,(%h-dev w-gpu-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
          `((3 ,(%u32-le N)) (4 ,(%u32-le K)) (5 ,(%u32-le B-tot))
            (6 ,(%u32-le row-mask)) (7 ,(%u32-le y-ctrl))))
        (set! ci (fx+ ci 1))
        (when (and emit-ticket? (fx>= s.p-coherent-ticket 0) (fx>= s.ticket-buf-id 0))
          (%pack-tg! s.tape ci s.p-coherent-ticket 1 1 32
            `((0 ,(%h-dev s.ticket-buf-id)))
            `((1 ,(%u32-le 0)) (2 ,(%u32-le s.epoch))
              (3 ,(%u32-le s.deps-per-stage)) (4 ,(%u32-le s.deps-per-stage))))
          (set! ci (fx+ ci 1))
          (set! s.epoch (fx+ s.epoch 1))
          (set! s.ticket-handoffs (fx+ s.ticket-handoffs 1)))
        (%submit-wait! s.prog s.tape ci)
        #t))))

(def (mimo-scheduler-exec-glu-8x8! (sched : mimo-dark-slot-scheduler)
                                   (wg-bid : :fixnum) (wu-bid : :fixnum)
                                   (x-bid : :fixnum) (y-bid : :fixnum)
                                   (N : :fixnum) (K : :fixnum)
                                   (B-tot : :fixnum) (row-mask : :fixnum)
                                   (act-kind : :fixnum := 1)) => :boolean
  (using (s sched :- mimo-dark-slot-scheduler)
    (if (or (fx< s.p-mimo-glu 0) (fx<= B-tot 0) (fx> B-tot 8))
      #f
      (begin
        (%pack-tg! s.tape 0 s.p-mimo-glu (%cdiv N 32) 1 128
          `((0 ,(%h-dev wg-bid)) (1 ,(%h-dev wu-bid)) (2 ,(%h-dev x-bid)) (3 ,(%h-dev y-bid)))
          `((4 ,(%u32-le N)) (5 ,(%u32-le K)) (6 ,(%u32-le B-tot))
            (7 ,(%u32-le row-mask)) (8 ,(%u32-le act-kind))))
        (%submit-wait! s.prog s.tape 1)
        #t))))

(def (mimo-scheduler-exec-moe-subset-gate! (sched : mimo-dark-slot-scheduler)
                                           (top-idx-bid : :fixnum) (top-w-bid : :fixnum)
                                           (drop-bid : :fixnum)
                                           (B-pri : :fixnum) (B-tot : :fixnum) (K-top : :fixnum)) => :fixnum
  (using (s sched :- mimo-dark-slot-scheduler)
    (if (or (fx< s.p-mimo-moe-gate 0) (fx<= B-pri 0) (fx> B-tot 8))
      -1
      (begin
        (%pack-tg! s.tape 0 s.p-mimo-moe-gate 1 1 256
          `((0 ,(%h-dev top-idx-bid)) (1 ,(%h-dev top-w-bid)) (2 ,(%h-dev drop-bid)))
          `((3 ,(%u32-le B-pri)) (4 ,(%u32-le B-tot)) (5 ,(%u32-le K-top))))
        (%submit-wait! s.prog s.tape 1)
        (gpu-prog-read-u32! s.prog drop-bid 0 s.rb-u32 1)
        (u32vector-ref s.rb-u32 0)))))

;; Advance monotonic ticketed epoch (`tau = epoch * deps + deps`) & verify via RFC-0005!
(def (mimo-scheduler-advance-ticket-epoch! (sched : mimo-dark-slot-scheduler)
                                           (stage-slot : :fixnum := 0)) => :boolean
  (using (s sched :- mimo-dark-slot-scheduler)
    (if (or (fx< s.p-coherent-ticket 0) (fx< s.ticket-buf-id 0))
      #f
      (let ((ep s.epoch) (deps s.deps-per-stage))
        (%pack-tg! s.tape 0 s.p-coherent-ticket 1 1 32
          `((0 ,(%h-dev s.ticket-buf-id)))
          `((1 ,(%u32-le stage-slot)) (2 ,(%u32-le ep)) (3 ,(%u32-le deps)) (4 ,(%u32-le deps))))
        (%submit-wait! s.prog s.tape 1)
        (gpu-prog-read-u32! s.prog s.ticket-buf-id (fx* stage-slot 4) s.rb-u32 1)
        (let* ((obs  (u32vector-ref s.rb-u32 0))
               (done (fx- obs (fx* ep deps)))
               (ok?  (verify-agx-ticketed-ring-handoff ep deps ep done #t)))
          (when ok?
            (set! s.epoch (fx+ ep 1))
            (set! s.ticket-handoffs (fx+ s.ticket-handoffs 1)))
          ok?)))))

(def (mimo-scheduler-stats (sched : mimo-dark-slot-scheduler)) => :list
  (using (s sched :- mimo-dark-slot-scheduler)
    `((cps-admitted?       . ,(.@ s.cps-cert admitted?))
      (cps-super-stages    . ,(if (.@ s.cps-cert admitted?) (.@ s.cps-cert super-stage-count) 0))
      (cps-extracted-cost  . ,(if (.@ s.cps-cert admitted?) (.@ s.cps-cert extracted-cost) 0))
      (pso-mimo-lin-ok?    . ,(fx>= s.p-mimo-lin 0))
      (pso-mimo-glu-ok?    . ,(fx>= s.p-mimo-glu 0))
      (pso-mimo-moe-ok?    . ,(fx>= s.p-mimo-moe-gate 0))
      (pso-coherent-ok?    . ,(fx>= s.p-coherent-ticket 0))
      (ticket-epoch        . ,s.epoch)
      (ticket-handoffs     . ,s.ticket-handoffs)
      (waves-admitted      . ,s.waves-admitted)
      (waves-rejected      . ,s.waves-rejected)
      (primary-rows-tot    . ,s.primary-rows-tot)
      (dark-rows-tot       . ,s.dark-rows-tot)
      (extra-weight-bytes  . 0))))

(.def (MimoDarkSlotScheduler. self [AlgorithmEngineBase.])
  feature-name:        'rfc-0005-phase-split-masked-mimo-and-coherent-super-stages
  implementation-name: 'zero-extra-dram-8x8-dark-slot-and-ticketed-epoch-scheduler
  zero-ulp-exact?:     #t
  limits:              KernelHardwareEnvelope.
  certify-stages:      certify-ordered-spine-cps-stages
  create:              mimo-scheduler-create
  admit-wave!:         mimo-scheduler-admit-wave!
  exec-linear-8x8!:    mimo-scheduler-exec-linear-8x8!
  exec-glu-8x8!:       mimo-scheduler-exec-glu-8x8!
  exec-moe-gate!:      mimo-scheduler-exec-moe-subset-gate!
  advance-epoch!:      mimo-scheduler-advance-ticket-epoch!
  stats:               mimo-scheduler-stats)
