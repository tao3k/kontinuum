;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_mixed_atomic_struct_and_latch_ordering_safety_spec.qnt`
;;; and Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/global-mixed-atomic-struct-and-latch-ordering-safety-attack.json`
;;; directly to REAL production modules:
;;;   - `std/ops/event-latch-ops.ss` (`create-event-latch`, `event-latch-signal!`,
;;;     `event-latch-wait-since!`, `event-latch-wait-predicate!`,
;;;     `event-latch-close!`, `event-latch-stats`)
;;;   - `std/protocols/objects.ss` (`clos-gen-cache-create`,
;;;     `clos-gen-cache-fast-fn`, `clos-gen-cache-call-fast!`,
;;;     `clos-gen-cache-sync!`, `execute-stage-for-regime`,
;;;     `make-compiled-stage-handle/checked`, `make-cached-stage-handle`)
;;;   - `std/lease/sparse-expert-residency.ss` (`create-sparse-expert-controller`,
;;;     `sparse-expert-admit-sub-wave!`, `sparse-expert-complete-sub-wave!`,
;;;     `sparse-expert-evict-unpinned!`, `sparse-expert-controller-stats`)

(import :std/sync/atomic
        :std/sync/completion
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/lease/sparse-expert-residency)

(include "itf-harness.ss")

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (%clos-ep gf-sym)
  (atomic-fxbox-ref (clos-epoch-box-for gf-sym) (memory-order acquire)))

(def (replay-backward-attack-trace! root)
  (let* ((gf-sym  'lower-protocol)
         (base-ep (%clos-ep gf-sym))
         (cache   (clos-gen-cache-create
                    gf-sym
                    (lambda (_gf _gen)
                      (let ((ep (%clos-ep gf-sym)))
                        (lambda (a b c) (list ep a b c))))))
         (steps   (jlist (jref root "steps")))
         (prev-ep base-ep)
         (regr    0))
    (for-each
      (lambda (step)
        (let* ((st           (jref step "state"))
               (claimed-ep   (jint (jref st "closEpoch")))
               (claimed-fn   (jint (jref st "closFnEpoch")))
               (claimed-regr (jint (jref st "closRegressions")))
               (target-ep    (fx+ base-ep claimed-ep)))
          (let bump ()
            (when (fx< (%clos-ep gf-sym) target-ep)
              (clos-bump-epoch! gf-sym)
              (bump)))
          (let* ((res (clos-gen-cache-call-fast! cache 1 2 3))
                 (got-ep (car res)))
            (when (fx< got-ep prev-ep)
              (set! regr (fx+ regr 1)))
            (set! prev-ep got-ep)
            ;; Monotonic-epoch `atomic-box` publication never regresses `fast-fn`
            ;; (`regr == 0` and `got-ep == target-ep`), so any attack trace claiming
            ;; `closRegressions == 1` or `closFnEpoch < closEpoch` is strictly rejected.
            (assert-eq! 'backward-attack-clos-fn-epoch (fx- got-ep base-ep) claimed-fn)
            (assert-eq! 'backward-attack-clos-regressions regr claimed-regr))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states  (jlist (jref root "states")))
             (gf-sym  'execute-stage-for-regime)
             (base-ep (%clos-ep gf-sym))
             (cache   (clos-gen-cache-create
                        gf-sym
                        (lambda (_gf _gen)
                          (let ((ep (%clos-ep gf-sym)))
                            (lambda (a b c) (fx- ep base-ep))))))
             (latch   (create-event-latch 'itf-latch))
             (ctrl    (create-sparse-expert-controller 8))
             (next-k  0)
             (pinned-stack '()))
        (let mk ((i 0))
          (when (fx< i 16)
            (sparse-expert-register! ctrl 0 i 2)
            (mk (fx+ i 1))))
        (for-each
          (lambda (st)
            (let ((act       (jstr st "lastAction"))
                  (q-cep     (jint (jref st "closEpoch")))
                  (q-cfn     (jint (jref st "closFnEpoch")))
                  (q-creg    (jint (jref st "closRegressions")))
                  (q-ctorn   (jint (jref st "closTornPairs")))
                  (q-lsig    (jint (jref st "latchSignals")))
                  (q-lep     (jint (jref st "latchEpoch")))
                  (q-lwake   (jint (jref st "latchWakeups")))
                  (q-lviol   (jint (jref st "latchOrderViolations")))
                  (q-cbud    (jint (jref st "ctrlBudget")))
                  (q-cres    (jint (jref st "ctrlResident")))
                  (q-cpin    (jint (jref st "ctrlPinned")))
                  (q-cviol   (jint (jref st "ctrlBudgetViolations"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "clos-bump-refresh")
                (clos-bump-epoch! gf-sym)
                (clos-gen-cache-call-fast! cache 1 2 3))
               ((string=? act "latch-signal")
                (event-latch-signal! latch))
               ((string=? act "latch-wait-wake")
                (let ((wres (event-latch-wait-since! latch 0 0.05)))
                  (assert-eq! 'itf-latch-wake-signaled wres 'signaled)))
               ((string=? act "ctrl-admit")
                (let ((k (cons 0 next-k)))
                  (set! next-k (fx+ next-k 1))
                  (let-values (((ok? slots) (sparse-expert-admit-sub-wave! ctrl (list k))))
                    (assert-true! 'itf-ctrl-admit-ok ok?)
                    (set! pinned-stack (cons slots pinned-stack)))))
               ((string=? act "ctrl-complete")
                (assert-true! 'itf-ctrl-has-pinned (pair? pinned-stack))
                (sparse-expert-complete-sub-wave! ctrl (car pinned-stack))
                (set! pinned-stack (cdr pinned-stack)))
               ((string=? act "ctrl-evict")
                (let* ((st-now (sparse-expert-controller-stats ctrl))
                       (res-now (cdr (assq 'resident-bytes st-now))))
                  (sparse-expert-evict-unpinned! ctrl (fxmax 0 (fx- res-now 2)))))
               (else (error "unknown action in ITF trace" act)))
              (let* ((got-rel (clos-gen-cache-call-fast! cache 1 2 3))
                     (lst     (event-latch-stats latch))
                     (cst     (sparse-expert-controller-stats ctrl)))
                (assert-eq! 'itf-clos-ep (fx- (%clos-ep gf-sym) base-ep) q-cep)
                (assert-eq! 'itf-clos-fn-ep got-rel q-cfn)
                (assert-eq! 'itf-clos-regr 0 q-creg)
                (assert-eq! 'itf-clos-torn 0 q-ctorn)
                (assert-eq! 'itf-latch-sig (cdr (assq 'signals lst)) q-lsig)
                (assert-eq! 'itf-latch-ep (cdr (assq 'epoch lst)) q-lep)
                (assert-eq! 'itf-latch-wake (cdr (assq 'wakeups lst)) q-lwake)
                (assert-eq! 'itf-latch-viol 0 q-lviol)
                (assert-eq! 'itf-ctrl-bud (cdr (assq 'expert-budget-bytes cst)) q-cbud)
                (assert-eq! 'itf-ctrl-res (cdr (assq 'resident-bytes cst)) q-cres)
                (assert-eq! 'itf-ctrl-pin (cdr (assq 'pinned-bytes cst)) q-cpin)
                (assert-eq! 'itf-ctrl-viol 0 q-cviol))))
          states)))))

;; Direct boundary-kill probe exercising `std/ops/event-latch-ops.ss`,
;; `std/protocols/objects.ss`, and `std/lease/sparse-expert-residency.ss`
;; on every edge condition so any source mutant is strictly killed.
(def (probe-boundary-mixed-atomic-and-latch!)
  ;; 1. `std/ops/event-latch-ops.ss`: signal, fast-wait, timeout, predicate wait,
  ;;    blocking wait, close idempotence, and `signals >= epoch` invariant.
  (let ((l (create-event-latch 'boundary-latch)))
    (assert-eq! 'el-init-ep (event-latch-epoch l) 0)
    (assert-true! 'el-init-open (not (event-latch-closed? l)))
    (assert-eq! 'el-timeout (event-latch-wait-since! l 0 0.002) 'timeout)
    (assert-eq! 'el-sig1 (event-latch-signal! l) 1)
    (assert-eq! 'el-fast-wake (event-latch-wait-since! l 0 0.05) 'signaled)
    ;; Future `since-epoch > ep` must time out, not fast-path return `'signaled`
    (assert-eq! 'el-future-since-timeout (event-latch-wait-since! l 2 0.002) 'timeout)
    (let ((st1 (event-latch-stats l)))
      (assert-eq! 'el-st1-ep (cdr (assq 'epoch st1)) 1)
      (assert-eq! 'el-st1-sig (cdr (assq 'signals st1)) 1)
      (assert-eq! 'el-st1-wake (cdr (assq 'wakeups st1)) 1))
    ;; Predicate wait: immediate true, timeout false, and genuine post-wait wakeup
    (assert-true! 'el-pred-true (event-latch-wait-predicate! l (lambda () #t) 0.02))
    (assert-true! 'el-pred-timeout (not (event-latch-wait-predicate! l (lambda () #f) 0.005 0.002)))
    (let* ((flag    (make-atomic-fxbox 0))
           (entered (make-completion 'el-pred-entered))
           (th (spawn (lambda ()
                        (let ((n 0))
                          (event-latch-wait-predicate!
                            l
                            (lambda ()
                              (set! n (fx+ n 1))
                              (when (fx= n 1) (completion-try-post! entered #t))
                              (fx= (atomic-fxbox-ref flag (memory-order acquire)) 1))
                            1.0))))))
      (completion-wait! entered)
      (atomic-fxbox-set! flag 1 (memory-order release))
      (event-latch-signal! l)
      (assert-true! 'el-pred-wake (host-thread-join! th)))
    ;; Blocking waiter unblocked cleanly by idempotent close
    (let* ((ep-before (event-latch-epoch l))
           (waiter (spawn (lambda () (event-latch-wait-since! l ep-before 1.0)))))
      (assert-true! 'el-close-first (event-latch-close! l))
      (assert-true! 'el-close-second (not (event-latch-close! l)))
      (assert-true! 'el-closed-now (event-latch-closed? l))
      (assert-eq! 'el-waiter-closed (host-thread-join! waiter) 'closed)
      (assert-eq! 'el-closed-fast (event-latch-wait-since! l 999 0.05) 'closed)))
  ;; 2. `std/protocols/objects.ss`: `clos-gen-cache`, compiled stage handles,
  ;;    and CLOS qualifier audit (`before`/`around`/`after`).
  (reset-stage-qualifier-audit-stats!)
  (let* ((audit0 (stage-qualifier-audit-stats))
         (st-obj (.o (:: self PipelineStageBase.)
                     (component-id := 'c19-stage)
                     (stage-id := 'c19-stage)
                     (.validate := (lambda () #t))
                     (.execute := (lambda (ctx) ctx)))))
    (assert-eq! 'audit0-before (cdr (assq 'before audit0)) 0)
    (assert-eq! 'audit0-around (cdr (assq 'around audit0)) 0)
    (assert-eq! 'audit0-after (cdr (assq 'after audit0)) 0)
    (assert-eq! 'exec-spec (execute-stage-for-regime 'spec-complete st-obj 'ctx-ok) 'ctx-ok)
    (let ((audit1 (stage-qualifier-audit-stats)))
      (assert-eq! 'audit1-before (cdr (assq 'before audit1)) 1)
      (assert-eq! 'audit1-around (cdr (assq 'around audit1)) 1)
      (assert-eq! 'audit1-after (cdr (assq 'after audit1)) 1))
    (let* ((sh (make-compiled-stage-handle/checked 's1 'c1 #t (lambda (x) x)))
           (gf 'lower-protocol)
           (c  (clos-gen-cache-create
                 gf
                 (lambda (_gf _gen)
                   (let ((ep (%clos-ep gf)))
                     (lambda (a b c3) (fx+ ep (fx+ a (fx+ b c3))))))))
           (ep0 (%clos-ep gf))
           (r0  (clos-gen-cache-call-fast! c 1 2 3))
           (ep1 (clos-bump-epoch! gf))
           (r1  (clos-gen-cache-call-fast! c 1 2 3))
           (r2  (clos-gen-cache-call-fast! c 1 2 3))
           (csh (make-cached-stage-handle 's2 'c2 c 'spec-complete st-obj)))
      (assert-true! 'sh-ok (compiled-stage-handle? sh))
      (assert-true! 'csh-ok (compiled-stage-handle? csh))
      (assert-true! 'c-fast-fn-proc (procedure? (clos-gen-cache-fast-fn c)))
      (assert-eq! 'c-r0 r0 (fx+ ep0 6))
      (assert-eq! 'c-r1 r1 (fx+ ep1 6))
      (assert-eq! 'c-r2 r2 (fx+ ep1 6))
      (assert-true! 'c-hits-ge-2 (fx>= (clos-gen-cache-hits c) 2))
      (assert-eq! 'c-misses-1 (clos-gen-cache-misses c) 1)
      (assert-eq! 'c-refreshes-1 (clos-gen-cache-refreshes c) 1)
      (assert-eq! 'c-epoch-eq (clos-gen-cache-epoch c) ep1)
      (assert-true! 'c-sync-clean (not (clos-gen-cache-sync! c)))
      (let ((cs-pos (.mix (.o name: 'c19-cad trigger-every: 2) CadenceStageProto.))
            (cs-zero (.mix (.o name: 'c19-cad-zero trigger-every: 0) CadenceStageProto.)))
        (assert-true! 'cad-fire-2 (.call cs-pos .should-fire? #f 2))
        (assert-true! 'cad-skip-3 (not (.call cs-pos .should-fire? #f 3)))
        (assert-true! 'cad-zero-never (not (.call cs-zero .should-fire? #f 2))))))
  ;; 3. `std/lease/sparse-expert-residency.ss`: leaf-gated byte/pin conservation
  ;;    and outside-gate callback safety (callback queries stats without deadlock!).
  (let* ((ctrl (create-sparse-expert-controller 6))
         (cb-stats-seen (make-atomic-fxbox 0)))
    (sparse-expert-register-spine! ctrl 'spine0 4)
    (sparse-expert-register! ctrl 0 0 2)
    (sparse-expert-register! ctrl 0 1 2)
    (sparse-expert-register! ctrl 0 2 2)
    (sparse-expert-register! ctrl 0 3 2)
    (let-values (((ok1 s1) (sparse-expert-admit-sub-wave!
                             ctrl '((0 . 0) (0 . 1))
                             #f
                             (lambda (_sl)
                               (when (pair? (sparse-expert-controller-stats ctrl))
                                 (atomic-fxbox-fetch-add! cb-stats-seen 1 (memory-order acquire-release)))))))
      (assert-true! 'ser-ok1 ok1)
      (assert-eq! 'ser-load-cb-no-deadlock (atomic-fxbox-ref cb-stats-seen (memory-order acquire)) 2)
      (sparse-expert-complete-sub-wave! ctrl s1)
      (let-values (((ok2 s2) (sparse-expert-admit-sub-wave!
                               ctrl '((0 . 2) (0 . 3))
                               (lambda (_sl)
                                 (when (pair? (sparse-expert-controller-stats ctrl))
                                   (atomic-fxbox-fetch-add! cb-stats-seen 1 (memory-order acquire-release)))))))
        (assert-true! 'ser-ok2 ok2)
        (assert-true! 'ser-evict-cb-no-deadlock (fx>= (atomic-fxbox-ref cb-stats-seen (memory-order acquire)) 3))
        (sparse-expert-complete-sub-wave! ctrl s2)
        (let ((st (sparse-expert-controller-stats ctrl)))
          (assert-true! 'ser-res-le-bud (fx<= (cdr (assq 'resident-bytes st)) 6))
          (assert-eq! 'ser-pin-0 (cdr (assq 'pinned-bytes st)) 0))))))

;; 8-thread SMP contention storm across:
;;   - `clos-gen-cache-call-fast!` + concurrent `clos-bump-epoch!`
;;   - `event-latch-signal!` + `event-latch-wait-since!` + `event-latch-stats` (`signals >= epoch`)
;;   - `sparse-expert-controller` concurrent wave admit/complete/prefetch/stats
(def (probe-concurrency-8thread-mixed-atomic-storm!)
  (let* ((gf-sym 'lower-protocol)
         (cache  (clos-gen-cache-create
                   gf-sym
                   (lambda (_gf _gen)
                     (let ((ep (%clos-ep gf-sym)))
                       (lambda (a b c) (fx+ ep (fx+ a (fx+ b c))))))))
         (latch  (create-event-latch 'storm-latch))
         (ctrl   (create-sparse-expert-controller 16))
         (errs   (make-atomic-fxbox 0)))
    (let mk ((i 0))
      (when (fx< i 16)
        (sparse-expert-register! ctrl 0 i 2)
        (mk (fx+ i 1))))
    (let ((workers
           (let spawn-lp ((tid 0) (acc '()))
             (if (fx>= tid 8)
               acc
               (spawn-lp
                 (fx+ tid 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let lp ((k 0))
                         (when (fx< k 40)
                           (when (fx= (fxmodulo k 8) 0)
                             (clos-bump-epoch! gf-sym))
                           (let ((v (clos-gen-cache-call-fast! cache 1 2 3)))
                             (unless (and (fixnum? v) (fx>= v 6))
                               (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                           (event-latch-signal! latch)
                           (let* ((st (event-latch-stats latch))
                                  (ep (cdr (assq 'epoch st)))
                                  (sg (cdr (assq 'signals st))))
                             (unless (fx>= sg ep)
                               (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                           (let ((key (cons 0 (fxmodulo (fx+ tid k) 16))))
                             (let-values (((ok? slots) (sparse-expert-admit-sub-wave! ctrl (list key))))
                               (when ok?
                                 (let* ((cst (sparse-expert-controller-stats ctrl))
                                        (res (cdr (assq 'resident-bytes cst)))
                                        (pin (cdr (assq 'pinned-bytes cst)))
                                        (bud (cdr (assq 'expert-budget-bytes cst))))
                                   (unless (and (fx>= pin 0) (fx<= pin res) (fx<= res bud))
                                     (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                                 (sparse-expert-complete-sub-wave! ctrl slots))))
                           (lp (fx+ k 1))))))
                   acc))))))
      (for-each host-thread-join! workers)
      (assert-eq! 'storm-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)
      (let ((lst (event-latch-stats latch))
            (cst (sparse-expert-controller-stats ctrl)))
        (assert-eq! 'storm-latch-320-signals (cdr (assq 'signals lst)) 320)
        (assert-eq! 'storm-latch-320-epoch (cdr (assq 'epoch lst)) 320)
        (assert-eq! 'storm-ctrl-zero-pinned-after (cdr (assq 'pinned-bytes cst)) 0)
        (assert-true! 'storm-ctrl-res-le-16 (fx<= (cdr (assq 'resident-bytes cst)) 16))))))

(def (main . args)
  (when (null? args)
    (error "usage: gxi global-mixed-atomic-struct-and-latch-ordering-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-mixed-atomic-and-latch!)
  (emit-refute-probe! "boundary" "global-mixed-atomic-struct-and-latch-ordering-safety:clos-latch-and-residency-bounds")
  (probe-concurrency-8thread-mixed-atomic-storm!)
  (emit-refute-probe! "concurrency" "global-mixed-atomic-struct-and-latch-ordering-safety:concurrent-8thread-mixed-atomic-storm"))
