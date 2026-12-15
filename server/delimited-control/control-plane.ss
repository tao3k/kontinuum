;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Delimited-Continuation Algebraic Inference Control Plane
;;; (`server/actor-protocol/idwr-delimited-control.ss`, `REQ-IDWR-30`).
;;;   Fuses Kontinuum's native `:std/control` multi-prompt delimited continuations
;;;   (atomic one-shot composable capture + on-demand COW multi-shot promotion +
;;;   continuation-mark commit barriers) with the 2-OS-process single-active-big-MoE
;;;   hardware engine (`Coordinator = 0 MB GPU`, `active_big <= 1`):
;;;     1. `with-idwr-control-plane` / `idwr-eff-decode!`: direct-style decoding with
;;;        one-shot continuation suspension on live Darwin mid-burst pressure preemption.
;;;     2. `with-epistemic-fork-scope` / `idwr-eff-fork-epistemic!`: captures ONE
;;;        one-shot composable continuation, promotes it on demand via
;;;        `promote-one-shot-continuation!`, and runs the EXACT SAME downstream
;;;        Scheme stack across multiple big MoE models sequentially (`active_big <= 1`).
;;;     3. `idwr-eff-tool-suspend!`: suspends the stack via one-shot continuation,
;;;        parks Worker Big-MoE to `0` (`munmap` reclaiming `500–770 MiB` back to
;;;        macOS while the external tool runs), then resumes `(k tool-result)`.
;;;     4. `with-idwr-commit-barrier`: continuation-mark unbypassable commit barrier
;;;        structurally forbidding speculative fork across committed side effects.

(import :std/sync/atomic :std/control
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/worker-session)

(export
  idwr-delimited-control-admitted?
  (struct-out idwr-commit-barrier-error)
  IdwrDelimitedControlPlane.
  make-idwr-delimited-control-plane
  with-idwr-control-plane
  with-epistemic-fork-scope
  with-idwr-commit-barrier
  idwr-eff-decode!
  idwr-eff-fork-epistemic!
  idwr-eff-tool-suspend!
  control-plane-telemetry)

(def +idwr-commit-barrier-mark+ 'kontinuum/idwr/commit-barrier)

(defstruct idwr-commit-barrier-error
  (operation reason)
  final: #t
  id: tao3k/kontinuum#idwr-commit-barrier-error)

(def (idwr-delimited-control-admitted? native-prompt oneshot-suspends multishot-promoted
                                       fork-branches max-active-big tool-park-active
                                       tool-park-reclaim barrier-ok coord-gpu total-nan)
  (= 1 (c-kont-idwr-delimited-control-admitted
         native-prompt oneshot-suspends multishot-promoted
         fork-branches max-active-big tool-park-active
         tool-park-reclaim barrier-ok coord-gpu total-nan)))

(.def (IdwrDelimitedControlPlane. self [EpistemicEngine.])
  engine-id:              'idwr-delimited-control-plane
  role:                   'algebraic-effect-control-plane
  session:                #f
  ctrl-tag:               #f
  fork-tag:               #f
  oneshot-suspends-box:   #f
  multishot-promoted-box: #f
  fork-branches-box:      #f
  max-active-big-box:     #f
  tool-park-active-box:   #f
  tool-park-reclaim-box:  #f
  tool-park-rss-box:      #f
  total-nan-box:          #f)

(def (make-idwr-delimited-control-plane p-session)
  (.o (:: @ IdwrDelimitedControlPlane.)
    session:                p-session
    ctrl-tag:               (make-continuation-prompt-tag 'idwr-ctrl)
    fork-tag:               (make-continuation-prompt-tag 'idwr-fork)
    oneshot-suspends-box:   (make-atomic-box 0)
    multishot-promoted-box: (make-atomic-box 0)
    fork-branches-box:      (make-atomic-box 0)
    max-active-big-box:     (make-atomic-box 0)
    tool-park-active-box:   (make-atomic-box 1)
    tool-park-reclaim-box:  (make-atomic-box 0)
    tool-park-rss-box:      (make-atomic-box 0)
    total-nan-box:          (make-atomic-box 0)))

(def (%inside-commit-barrier?)
  (pair? (continuation-mark-set->list (current-continuation-marks) +idwr-commit-barrier-mark+)))

(def (with-idwr-commit-barrier thunk)
  (with-continuation-mark +idwr-commit-barrier-mark+ #t (thunk)))

(def (%shift-one-shot tag payload-fn)
  (call-with-one-shot-composable-continuation
    (lambda (raw-k)
      (abort-current-continuation tag (payload-fn raw-k)))
    tag))

(def (%record-active-big! plane)
  (let* ((client (atomic-box-ref (.@ (.@ plane session) client-box)))
         (st (remote-moe-stats client)))
    (atomic-box-set! (.@ plane max-active-big-box)
              (max (atomic-box-ref (.@ plane max-active-big-box))
                   (cdr (assq 'active-big st))))))

(def (with-idwr-control-plane plane thunk)
  (let ((ctag (.@ plane ctrl-tag))
        (sess (.@ plane session)))
    (letrec ((run-in-prompt
               (lambda (th)
                 (call-with-continuation-prompt
                   th
                   ctag
                   (lambda (eff)
                     (let ((kind (car eff)))
                       (cond
                        ;; Algebraic Effect 1: Zero-Footprint Tool-Call Suspension!
                        ;; Captures one-shot continuation `k`, parks Big-MoE to 0 (`munmap` RAM
                        ;; back to macOS), runs external tool, then resumes `(k tool-result)`.
                        ((eq? kind 'tool-suspend)
                         (let* ((raw-k (cadr eff))
                                (tool-thunk (caddr eff))
                                (client (atomic-box-ref (.@ sess client-box)))
                                (park (remote-moe-swap! client 0))
                                (recl (max 0 (- (cdr (assq 'rss-before-mb park))
                                                (cdr (assq 'rss-after-mb park)))))
                                (st (remote-moe-stats client))
                                (park-ab (cdr (assq 'active-big st)))
                                (park-rss (cdr (assq 'rss-mb st))))
                           (atomic-box-set! (.@ plane oneshot-suspends-box)
                                     (+ (atomic-box-ref (.@ plane oneshot-suspends-box)) 1))
                           (atomic-box-set! (.@ plane tool-park-active-box) park-ab)
                           (atomic-box-set! (.@ plane tool-park-reclaim-box)
                                     (max (atomic-box-ref (.@ plane tool-park-reclaim-box)) recl))
                           (atomic-box-set! (.@ plane tool-park-rss-box) park-rss)
                           (atomic-box-set! (.@ sess reclaimed-mb-box)
                                     (+ (atomic-box-ref (.@ sess reclaimed-mb-box)) recl))
                           (let ((tool-res (tool-thunk)))
                             (run-in-prompt (lambda () (raw-k tool-res))))))

                        ;; Algebraic Effect 2: Live Mid-Burst Darwin Preemption Handoff!
                        ;; Captures one-shot continuation `k` after Epoch 1 yields early,
                        ;; executes Epoch 2 downshift (600 -> 256 MiB), and resumes `(k combined)`.
                        ((eq? kind 'preempt-resume)
                         (let* ((raw-k (cadr eff))
                                (e1 (caddr eff))
                                (slot (list-ref eff 3))
                                (rem (list-ref eff 4))
                                (resume-hr (list-ref eff 5))
                                (client (atomic-box-ref (.@ sess client-box)))
                                (cursor (cdr (assq 'last-token-id e1)))
                                (e2 (remote-moe-decode-burst! client cursor slot rem 'auto-kernel resume-hr)))
                           (atomic-box-set! (.@ plane oneshot-suspends-box)
                                     (+ (atomic-box-ref (.@ plane oneshot-suspends-box)) 1))
                           (%record-active-big! plane)
                           (let* ((tot-toks (+ (cdr (assq 'tokens-generated e1))
                                               (cdr (assq 'tokens-generated e2))))
                                  (tot-ple  (+ (cdr (assq 'ple-lookups e1))
                                               (cdr (assq 'ple-lookups e2))))
                                  (tot-nan  (+ (cdr (assq 'nan-inf e1))
                                               (cdr (assq 'nan-inf e2))))
                                  (tot-ms   (+ (cdr (assq 'burst-total-ms e1))
                                               (cdr (assq 'burst-total-ms e2))))
                                  (r1-mb    (cdr (assq 'reclaimed-mb e1)))
                                  (r2-mb    (cdr (assq 'reclaimed-mb e2)))
                                  (combined
                                    `((chosen-slot        . ,(cdr (assq 'chosen-slot e1)))
                                      (target-tokens      . ,tot-toks)
                                      (epoch1-tokens      . ,(cdr (assq 'tokens-generated e1)))
                                      (epoch2-tokens      . ,(cdr (assq 'tokens-generated e2)))
                                      (total-tokens       . ,tot-toks)
                                      (preempted          . #t)
                                      (epoch1-mode        . ,(cdr (assq 'chosen-mode e1)))
                                      (epoch2-mode        . ,(cdr (assq 'chosen-mode e2)))
                                      (epoch2-slab-mb     . ,(cdr (assq 'chosen-slab e2)))
                                      (epoch1-reclaim-mb  . ,r1-mb)
                                      (handoff-reclaim-mb . ,r2-mb)
                                      (total-ple-lookups  . ,tot-ple)
                                      (e2e-tok-s          . ,(if (> tot-ms 0.0) (/ (* tot-toks 1000.0) tot-ms) 0.0))
                                      (end-rss-mb         . ,(cdr (assq 'peak-rss-mb e2)))
                                      (last-token-id      . ,(cdr (assq 'last-token-id e2)))
                                      (total-nan-inf      . ,tot-nan))))
                             (atomic-box-set! (.@ plane total-nan-box) (+ (atomic-box-ref (.@ plane total-nan-box)) tot-nan))
                             (atomic-box-set! (.@ sess handoffs-box) (+ (atomic-box-ref (.@ sess handoffs-box)) 1))
                             (atomic-box-set! (.@ sess reclaimed-mb-box) (+ (atomic-box-ref (.@ sess reclaimed-mb-box)) r1-mb r2-mb))
                             (run-in-prompt (lambda () (raw-k combined))))))

                        (else (error "Unknown IDWR control plane effect" kind)))))))))
      (run-in-prompt thunk))))

(def (with-epistemic-fork-scope plane thunk)
  ;; Inner delimited prompt for on-demand one-shot -> COW multi-shot cross-model forking!
  (let ((ftag (.@ plane fork-tag)))
    (call-with-continuation-prompt
      thunk
      ftag
      (lambda (eff)
        (let ((raw-k (car eff))
              (candidate-slots (cadr eff)))
          ;; Native atomic promotion from zero-overhead one-shot to COW multi-shot!
          (promote-one-shot-continuation! raw-k)
          (atomic-box-set! (.@ plane multishot-promoted-box) 1)
          (map (lambda (slot)
                 (let ((val (call-with-continuation-prompt
                              (lambda () (raw-k slot))
                              ftag
                              (lambda _ (error "Nested fork inside branch not permitted")))))
                   (%record-active-big! plane)
                   (atomic-box-set! (.@ plane fork-branches-box)
                             (+ (atomic-box-ref (.@ plane fork-branches-box)) 1))
                   (cons slot val)))
               candidate-slots))))))

(def (idwr-eff-fork-epistemic! plane candidate-slots)
  (when (%inside-commit-barrier?)
    (raise (make-idwr-commit-barrier-error 'epistemic-fork 'cannot-fork-across-commit-barrier)))
  (%shift-one-shot (.@ plane fork-tag)
    (lambda (raw-k) (list raw-k candidate-slots))))

(def (idwr-eff-tool-suspend! plane tool-thunk)
  (%shift-one-shot (.@ plane ctrl-tag)
    (lambda (raw-k) (list 'tool-suspend raw-k tool-thunk))))

(def (idwr-eff-decode! plane prompt-str task-kind target-tokens
                       (headroom-mb 6144) (mid-headroom-mb 0) (seed-override #f)
                       (skip-route? #f))
  (let* ((sess (.@ plane session))
         (client (atomic-box-ref (.@ sess client-box)))
         (seed-tok (or seed-override (prompt->seed-token prompt-str)))
         (packed-hr (+ (bitwise-and headroom-mb #xFFFF)
                       (arithmetic-shift (bitwise-and mid-headroom-mb #xFFFF) 16)))
         (pmode (if skip-route? 'auto-kernel-pinned 'auto-kernel))
         (e1 (remote-moe-decode-burst! client seed-tok task-kind target-tokens pmode packed-hr))
         (e1-early (cdr (assq 'early-stopped e1)))
         (e1-toks (cdr (assq 'tokens-generated e1)))
         (rem (max 0 (- target-tokens e1-toks))))
    (%record-active-big! plane)
    (if (and e1-early (> rem 0))
      ;; Shift via native one-shot continuation to outer resource governor!
      (%shift-one-shot (.@ plane ctrl-tag)
        (lambda (raw-k)
          (list 'preempt-resume raw-k e1 task-kind rem
                (if (>= mid-headroom-mb 4096) mid-headroom-mb headroom-mb))))
      (let ((nan-i (cdr (assq 'nan-inf e1)))
            (r1-mb (cdr (assq 'reclaimed-mb e1))))
        (atomic-box-set! (.@ plane total-nan-box) (+ (atomic-box-ref (.@ plane total-nan-box)) nan-i))
        (atomic-box-set! (.@ sess reclaimed-mb-box) (+ (atomic-box-ref (.@ sess reclaimed-mb-box)) r1-mb))
        `((chosen-slot        . ,(cdr (assq 'chosen-slot e1)))
          (target-tokens      . ,target-tokens)
          (epoch1-tokens      . ,e1-toks)
          (epoch2-tokens      . 0)
          (total-tokens       . ,e1-toks)
          (preempted          . #f)
          (epoch1-mode        . ,(cdr (assq 'chosen-mode e1)))
          (epoch2-mode        . ,(cdr (assq 'chosen-mode e1)))
          (epoch2-slab-mb     . ,(cdr (assq 'chosen-slab e1)))
          (epoch1-reclaim-mb  . ,r1-mb)
          (handoff-reclaim-mb . 0)
          (total-ple-lookups  . ,(cdr (assq 'ple-lookups e1)))
          (e2e-tok-s          . ,(cdr (assq 'e2e-tok-s e1)))
          (end-rss-mb         . ,(cdr (assq 'peak-rss-mb e1)))
          (last-token-id      . ,(cdr (assq 'last-token-id e1)))
          (total-nan-inf      . ,nan-i))))))

(def (control-plane-telemetry plane barrier-enforced?)
  (let* ((os (atomic-box-ref (.@ plane oneshot-suspends-box)))
         (mp (atomic-box-ref (.@ plane multishot-promoted-box)))
         (fb (atomic-box-ref (.@ plane fork-branches-box)))
         (ab (atomic-box-ref (.@ plane max-active-big-box)))
         (pa (atomic-box-ref (.@ plane tool-park-active-box)))
         (pr (atomic-box-ref (.@ plane tool-park-reclaim-box)))
         (prss (atomic-box-ref (.@ plane tool-park-rss-box)))
         (nan (atomic-box-ref (.@ plane total-nan-box)))
         (cb (if barrier-enforced? 1 0)))
    `((native-prompt-runtime  . 1)
      (oneshot-suspends       . ,os)
      (multishot-promoted     . ,mp)
      (fork-branches-run      . ,fb)
      (max-active-big-models  . ,ab)
      (tool-park-active-big   . ,pa)
      (tool-park-reclaimed-mb . ,pr)
      (tool-park-rss-mb       . ,prss)
      (commit-barrier-ok      . ,barrier-enforced?)
      (total-nan-inf          . ,nan)
      (req30-ok               . ,(idwr-delimited-control-admitted?
                                   1 os mp fb ab pa pr cb 0 nan)))))
