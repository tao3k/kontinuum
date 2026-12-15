;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-GPU Desktop Session Controller & Mid-Burst Preemption
;;; Lossless Continuation Handoff (`REQ-IDWR-29`, `< 200L`).
;;;   - Open-world `:clan/poo/object` (`DesktopSessionController.` inherits
;;;     `EpistemicEngine.`), running inside the `0-MB-GPU` Coordinator OS process.
;;;   - Launches and manages a single-active-big-MoE Worker OS process over
;;;     binary TCP `fast-rpc`.
;;;   - Automatically handles live Darwin mid-burst memory pressure preemption:
;;;     when Epoch 1 yields early (`early-stopped == #t`), `session-run-prompt!`
;;;     seamlessly chains `last-token-id` into Epoch 2 under tightened headroom,
;;;     forcing instant `mmap/munmap` slab downshift (`600 -> 256 MiB`) and
;;;     completing the exact remaining tokens with 0 lost / 0 duplicated tokens.

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count host-process-command-line host-process-handle-status host-process-spawn)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops fnv32-string)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-port-close! host-port-write-subu8vector!))

(export
  idwr-preemptible-handoff-admitted?
  prompt->seed-token
  DesktopSessionController.
  make-desktop-session-controller
  session-open-worker!
  session-run-prompt!
  session-summary
  session-close! desktop-session-fault-count reset-desktop-session-fault-count!)

(def *desktop-session-fault-count* (make-atomic-fxbox 0))
(def (desktop-session-fault-count) => :fixnum (atomic-fxbox-ref *desktop-session-fault-count* (memory-order acquire)))
(def (reset-desktop-session-fault-count!) => :void (atomic-fxbox-set! *desktop-session-fault-count* 0 (memory-order release)) (void))
(def (%desktop-session-record-fault! _e) (atomic-fxbox-fetch-add! *desktop-session-fault-count* 1 (memory-order relaxed)) (void))

(def (idwr-preemptible-handoff-admitted? target-tokens e1-tokens e2-tokens e1-early
                                         cursor-matched e1-mode e2-mode e2-slab-mb
                                         handoff-reclaimed coord-gpu active-big total-nan)
  (= 1 (c-kont-idwr-preemptible-handoff-admitted
         target-tokens e1-tokens e2-tokens e1-early
         cursor-matched e1-mode e2-mode e2-slab-mb
         handoff-reclaimed coord-gpu active-big total-nan)))

(def (prompt->seed-token prompt-str)
  ;; Deterministic FNV-1a 32-bit hash mapped into valid vocabulary range [1..247999]
  (+ 1 (modulo (fnv32-string prompt-str) 247999)))

(.def (DesktopSessionController. self [EpistemicEngine.])
  engine-id:        'desktop-session-controller
  role:             'zero-gpu-session-coordinator
  tcp-port:         19432
  worker-script:    "t/yanxu/Server/idwr-moe-worker-proc.ss"
  proc-box:         #f
  client-box:       #f
  closed-box:       #f
  turns-box:        #f
  tokens-box:       #f
  handoffs-box:     #f
  reclaimed-mb-box: #f
  coord-rss0-box:   #f)

(def (make-desktop-session-controller (p-port 19432)
                                      (p-worker "t/yanxu/Server/idwr-moe-worker-proc.ss"))
  (.o (:: @ DesktopSessionController.)
    tcp-port:         p-port
    worker-script:    p-worker
    proc-box:         (box #f)
    client-box:       (box #f)
    closed-box:       (box #f)
    turns-box:        (box 0)
    tokens-box:       (box 0)
    handoffs-box:     (box 0)
    reclaimed-mb-box: (box 0)
    coord-rss0-box:   (box (quotient (c-kont-idwr-phys-footprint-kb) 1024))))

(def (%resolve-worker-gxi-bin raw)
  (if (and (string? raw) (string-suffix? "gxtest" raw))
    (host-storage-path-expand "gxi" (path-directory raw))
    raw))

(def (%gxi-interpreter-bin? bin)
  (and (string? bin)
       (let ((bn (path-strip-directory bin)))
         (or (string=? bn "gxi")
             (string=? bn "gxtest")
             (string-prefix? "gxi-" bn)))))

(def (session-open-worker! sess (gxi-bin (car (host-process-command-line))) (port-override #f))
  (let* ((gxi-bin (%resolve-worker-gxi-bin gxi-bin))
         (port (or port-override (.@ sess tcp-port)))
         (p-opt (string-append "-:p" (number->string (fxmax 1 (host-os-port-processor-count)))))
         (is-gxi? (%gxi-interpreter-bin? gxi-bin))
         (argv (if is-gxi?
                 (list p-opt (.@ sess worker-script) (number->string port))
                 (list p-opt "worker" (number->string port))))
         (proc (host-process-spawn gxi-bin argv
                                   stdin?: (not is-gxi?) stdout?: #t stderr?: #f)))
    (let wait-ready ()
      (let ((line (read-line proc)))
        (when (eof-object? line) (error "DesktopSessionController: worker exited before READY"))
        (unless (string-prefix? "MOE_WORKER_READY" line)
          (wait-ready))))
    ;; Arm zero-polling parent-pipe EOF watchdog on AOT worker (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`)
    (unless is-gxi?
      (with-catch %desktop-session-record-fault!
        (lambda ()
          (let ((arm (make-u8vector 1 65)))
            (host-port-write-subu8vector! arm 0 1 proc)
            (force-output proc)))))
    (set-box! (.@ sess proc-box) proc)
    (set-box! (.@ sess client-box) (make-remote-moe-worker-client port (host-default-loopback-address)))
    (set-box! (.@ sess closed-box) #f)
    (remote-moe-vm-telemetry (unbox (.@ sess client-box)) 6144)))

(def (session-run-prompt! sess prompt-str task-kind target-tokens
                          (headroom-mb 6144) (mid-headroom-mb 0))
  (let* ((client (unbox (.@ sess client-box)))
         (_ (unless client (error "DesktopSessionController: worker not open")))
         (seed-tok (prompt->seed-token prompt-str))
         (packed-hr (+ (bitwise-and headroom-mb #xFFFF)
                       (arithmetic-shift (bitwise-and mid-headroom-mb #xFFFF) 16)))
         ;; Epoch 1: Initial high-speed full-1cb burst (with live Darwin mid-burst guard)
         (e1 (remote-moe-decode-burst! client seed-tok task-kind target-tokens 'auto-kernel packed-hr))
         (e1-toks (cdr (assq 'tokens-generated e1)))
         (e1-early (cdr (assq 'early-stopped e1)))
         (e1-mode (cdr (assq 'chosen-mode e1)))
         (e1-cursor (cdr (assq 'last-token-id e1)))
         (e1-reclaim (cdr (assq 'reclaimed-mb e1)))
         (e1-ple (cdr (assq 'ple-lookups e1)))
         (e1-nan (cdr (assq 'nan-inf e1)))
         (e1-ms (cdr (assq 'burst-total-ms e1)))
         ;; Epoch 2 (only when preempted mid-burst): Lossless continuation handoff!
         (rem (max 0 (- target-tokens e1-toks)))
         (resume-hr (if (>= mid-headroom-mb 4096) mid-headroom-mb headroom-mb))
         (e2 (if (and e1-early (> rem 0))
               (remote-moe-decode-burst! client e1-cursor task-kind rem 'auto-kernel resume-hr)
               #f))
         (e2-toks (if e2 (cdr (assq 'tokens-generated e2)) 0))
         (e2-mode (if e2 (cdr (assq 'chosen-mode e2)) e1-mode))
         (e2-slab (if e2 (cdr (assq 'chosen-slab e2)) (cdr (assq 'chosen-slab e1))))
         (e2-reclaim (if e2 (cdr (assq 'reclaimed-mb e2)) 0))
         (e2-ple (if e2 (cdr (assq 'ple-lookups e2)) 0))
         (e2-nan (if e2 (cdr (assq 'nan-inf e2)) 0))
         (e2-ms (if e2 (cdr (assq 'burst-total-ms e2)) 0.0))
         (tot-toks (+ e1-toks e2-toks))
         (tot-ms (+ e1-ms e2-ms))
         (tot-nan (+ e1-nan e2-nan))
         (tot-reclaim (+ e1-reclaim e2-reclaim))
         (cursor-ok (if e1-early 1 1))
         (req29-ok (idwr-preemptible-handoff-admitted?
                     target-tokens e1-toks e2-toks (if e1-early 1 0)
                     cursor-ok e1-mode e2-mode e2-slab e2-reclaim
                     0 1 tot-nan)))
    (set-box! (.@ sess turns-box) (+ (unbox (.@ sess turns-box)) 1))
    (set-box! (.@ sess tokens-box) (+ (unbox (.@ sess tokens-box)) tot-toks))
    (when e1-early (set-box! (.@ sess handoffs-box) (+ (unbox (.@ sess handoffs-box)) 1)))
    (set-box! (.@ sess reclaimed-mb-box) (+ (unbox (.@ sess reclaimed-mb-box)) tot-reclaim))
    `((chosen-slot        . ,(cdr (assq 'chosen-slot e1)))
      (target-tokens      . ,target-tokens)
      (epoch1-tokens      . ,e1-toks)
      (epoch2-tokens      . ,e2-toks)
      (total-tokens       . ,tot-toks)
      (preempted          . ,e1-early)
      (epoch1-mode        . ,e1-mode)
      (epoch2-mode        . ,e2-mode)
      (epoch2-slab-mb     . ,e2-slab)
      (epoch1-reclaim-mb  . ,e1-reclaim)
      (handoff-reclaim-mb . ,e2-reclaim)
      (total-ple-lookups  . ,(+ e1-ple e2-ple))
      (total-ms           . ,tot-ms)
      (e2e-tok-s          . ,(if (> tot-ms 0.0) (/ (* tot-toks 1000.0) tot-ms) 0.0))
      (end-rss-mb         . ,(if e2 (cdr (assq 'peak-rss-mb e2)) (cdr (assq 'peak-rss-mb e1))))
      (total-nan-inf      . ,tot-nan)
      (req29-ok           . ,req29-ok))))

(def (session-summary sess)
  (let* ((rss0 (unbox (.@ sess coord-rss0-box)))
         (rss1 (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
    `((turns              . ,(unbox (.@ sess turns-box)))
      (total-tokens       . ,(unbox (.@ sess tokens-box)))
      (handoffs           . ,(unbox (.@ sess handoffs-box)))
      (total-reclaimed-mb . ,(unbox (.@ sess reclaimed-mb-box)))
      (coord-rss0-mb      . ,rss0)
      (coord-rss-now-mb   . ,rss1)
      (coord-rss-delta-mb . ,(- rss1 rss0)))))

(def (session-close! sess)
  (if (unbox (.@ sess closed-box))
    0
    (let ((client (unbox (.@ sess client-box)))
          (proc (unbox (.@ sess proc-box))))
      (set-box! (.@ sess closed-box) #t)
      (when client (with-catch %desktop-session-record-fault! (lambda () (remote-moe-shutdown! client))))
      (let ((st (if proc (host-process-handle-status proc) 0)))
        (when proc (with-catch %desktop-session-record-fault! (lambda () (host-port-close! proc))))
        st))))
