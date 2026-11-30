;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; High-concurrency delimited control (`:std/control`) and atomic one-shot
;;; (`:std/sync/atomic`) stress scenarios and upstream conformance probes.

(import :tao3k/kontinuum/csrc/ffi
        "../../runtime/concurrency/objects.ss"
        "../../runtime/continuation/funcs.ss"
        "../../runtime/continuation/objects.ss"
        "./types.ss")
(export run-control-atomic-stress
        probe-oneshot-barrier-precheck)

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/control) #t))
  (import (prefix-in :std/control ctrl.))

  (def %eff-tail-score (ctrl.make-effect 'kont-tail-score))
  (def %eff-cow-branch (ctrl.make-effect 'kont-cow-branch))

  (def (%run-algebraic-cow-effects (cow-branches : :fixnum))
    (let ((tail-count 0) (expanded-cow 0))
      (let-values (((_ zero-leak?)
                    (with-cow-arena (+ (* cow-branches 4) 32) 256 2
                      (lambda (_arena root)
                        (ctrl.with-handler
                          ((tail: (%eff-tail-score x)
                             (set! tail-count (fx+ tail-count 1))
                             (fx* x 2))
                           ((%eff-cow-branch k branches)
                            (map (lambda (b)
                                   (with-cow-fork root 1
                                     (lambda (_child)
                                       (set! expanded-cow (fx+ expanded-cow 1))
                                       (ctrl.resume-multishot k b))))
                                 branches)))
                          (let* ((bid (ctrl.perform %eff-cow-branch (range-list cow-branches)))
                                 (s1 (ctrl.perform %eff-tail-score (fx+ bid 1)))
                                 (s2 (ctrl.perform %eff-tail-score (fx+ bid 2))))
                            (fx+ s1 s2)))))))
        (values expanded-cow tail-count zero-leak?))))

  ;;; Live probe checking whether a barrier-entry-rejected one-shot continuation
  ;;; (`call/1cc`) remains live instead of being consumed before barrier validation.
  (def (probe-oneshot-barrier-precheck)
    => barrier-precheck-report
    (let ((tag (ctrl.make-continuation-prompt-tag 'barrier-precheck))
          (captured-k #f)
          (raised? #f))
      (ctrl.call-with-continuation-prompt
        (lambda ()
          (ctrl.call-with-continuation-barrier
            (lambda ()
              (ctrl.call/1cc
                (lambda (k)
                  (set! captured-k k)
                  'captured-inside-barrier)
                tag)))
          (with-catch
            (lambda (_e) (set! raised? #t) 'blocked)
            (lambda () (captured-k 'illegal-entry-into-barrier))))
        tag
        values)
      (let* ((consumed? (and captured-k (ctrl.one-shot-continuation-consumed? captured-k)))
             (verdict (if (and raised? (not consumed?))
                        'preserves-live
                        'burned-before-barrier-check)))
        (make-barrier-precheck-report raised? consumed? verdict)))))

 (else
  (def (%run-algebraic-cow-effects (cow-branches : :fixnum))
    (let ((tail-count 0) (expanded-cow 0))
      (let-values (((_ zero-leak?)
                    (with-cow-arena (+ (* cow-branches 4) 32) 256 2
                      (lambda (_arena root)
                        (let ((tag-cow (make-inference-prompt-tag 'cow-branches)))
                          (call-with-prompt-tag
                            tag-cow
                            (lambda ()
                              (let ((bid (shift-to-prompt-tag
                                           tag-cow
                                           (lambda (k)
                                             (map (lambda (b)
                                                    (with-cow-fork root 1
                                                      (lambda (_child)
                                                        (set! expanded-cow (fx+ expanded-cow 1))
                                                        (k b))))
                                                  (range-list cow-branches))))))
                                (set! tail-count (fx+ tail-count 2))
                                (fx+ (fx* (fx+ bid 1) 2) (fx* (fx+ bid 2) 2))))
                            values))))))
        (values expanded-cow tail-count zero-leak?))))

  (def (probe-oneshot-barrier-precheck)
    => barrier-precheck-report
    (make-barrier-precheck-report #f #f 'portable-skip))))

;;; Barrier-synchronized concurrent one-shot CAS race, absorbing consumed-state
;;; check, continuation barrier capture rejection, and COW algebraic effects.
(def (run-control-atomic-stress (contenders : :fixnum := 32)
                                (cow-branches : :fixnum := 8))
  => control-atomic-report
  (let ((winners (make-fx-counter 0))
        (rejected (make-fx-counter 0))
        (gate (make-sync-barrier contenders))
        (guard (make-linear-oneshot (lambda (tid) (fx+ tid 100))))
        (promo-blocked? #f)
        (barrier-blocked? #f))
    (with-thread-nursery
      (lambda (nursery)
        (let loop ((i 0))
          (when (fx< i contenders)
            (let ((tid i))
              (spawn-in-nursery nursery
                (lambda ()
                  (sync-barrier-wait! gate)
                  (with-catch
                    (lambda (_e) (fx-counter-add! rejected 1))
                    (lambda ()
                      (let ((v (invoke-linear-oneshot! guard tid)))
                        (when (fx= v (fx+ tid 100))
                          (fx-counter-add! winners 1))))))))
            (loop (fx+ i 1))))))
    (with-catch
      (lambda (_e) (set! promo-blocked? (linear-oneshot-consumed? guard)))
      (lambda () (promote-linear-oneshot! guard)))
    (let ((tag-b (make-inference-prompt-tag 'barrier-check)))
      (call-with-prompt-tag
        tag-b
        (lambda ()
          (call-with-effect-barrier
            (lambda ()
              (with-catch
                (lambda (_e) (set! barrier-blocked? #t) 'blocked)
                (lambda ()
                  (shift-to-prompt-tag tag-b (lambda (k) (k 'unexpected))))))))
        values))
    (let-values (((expanded-cow tail-count zero-leak?)
                  (%run-algebraic-cow-effects cow-branches)))
      (make-control-atomic-report
        contenders
        (fx-counter-ref winners)
        (fx-counter-ref rejected)
        promo-blocked?
        barrier-blocked?
        expanded-cow
        tail-count
        (if zero-leak? 0 1)
        zero-leak?))))
