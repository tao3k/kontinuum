;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `C4PreSubmitHookAndDflashPromptGroundLaw.lean` (`SB-18b`)
;;; & `c4_pre_submit_hook_and_dflash_prompt_ground_spec.qnt`.

(import :std/test
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 new-graph-tape-encoder
                 graph-tape-set-pre-submit-hook!
                 graph-tape-encoder-pre-submit-hook
                 graph-tape-run-pre-submit!
                 graph-tape-set-post-op-hook!
                 graph-tape-encoder-post-op-hook)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-sync!
                 c4-register-pre-submit-hook!
                 c4-register-post-tap-hook!
                 c4-rewriter-stack-set-superstage!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 dflash-tap-grid-rows
                 dflash-effective-chunk-tap-bounds
                 dflash-chunk-ground-plan))

(export c4-pre-submit-hook-and-dflash-prompt-ground-pbt-test)

(def c4-pre-submit-hook-and-dflash-prompt-ground-pbt-test
  (test-suite "SB-18b C4 Pre-Submit Hook Preservation & Warm-Cache Full-Prompt DFlash Grounding PBT"

    (test-case "c4-register-pre-submit-hook! is strictly idempotent and preserves external base hook"
      (let* ((tenc (new-graph-tape-encoder 1 void void void void))
             (ext-calls 0)
             (df1-calls 0)
             (df2-calls 0)
             (df3-calls 0))
        (graph-tape-set-pre-submit-hook! tenc 'ext-pre
          (lambda (_enc _os _oe _B _p0 _lm? _akb) (set! ext-calls (fx+ ext-calls 1))))
        (c4-register-pre-submit-hook! tenc 'dflash-tap-rows
          (lambda (_enc _os _oe _B _p0 _lm? _akb) (set! df1-calls (fx+ df1-calls 1))))
        (c4-register-pre-submit-hook! tenc 'dflash-tap-rows
          (lambda (_enc _os _oe _B _p0 _lm? _akb) (set! df2-calls (fx+ df2-calls 1))))
        (c4-register-pre-submit-hook! tenc 'dflash-tap-rows
          (lambda (_enc _os _oe _B _p0 _lm? _akb) (set! df3-calls (fx+ df3-calls 1))))
        (let ((hook (graph-tape-encoder-pre-submit-hook tenc)))
          (check (car hook) => '(c4-pre-submit dflash-tap-rows ext-pre)))
        (graph-tape-run-pre-submit! tenc 0 1 51 0 #f 0)
        (check ext-calls => 1)
        (check df1-calls => 0)
        (check df2-calls => 0)
        (check df3-calls => 1)))

    (test-case "c4-rewriter-stack-sync! NEVER wipes registered pre-submit or post-tap hooks on re-sync or detach"
      (let* ((tenc (new-graph-tape-encoder 1 void void void void))
             (stk  (create-c4-rewriter-stack))
             (ext-pre 0)
             (df-pre 0)
             (df-post 0)
             (last-B 0))
        (graph-tape-set-pre-submit-hook! tenc 'ext-pre
          (lambda (_enc _os _oe _B _p0 _lm? _akb) (set! ext-pre (fx+ ext-pre 1))))
        ;; Simulate open-epistemic-chat-driver order:
        ;; 1. Force C4 stack installed flag active via a dummy sync cycle (empty -> set -> clear)
        (c4-register-pre-submit-hook! tenc 'dflash-tap-rows
          (lambda (_enc _os _oe B _p0 _lm? _akb)
            (set! df-pre (fx+ df-pre 1))
            (set! last-B B)))
        (c4-register-post-tap-hook! tenc '(dflash-mtap 6 10 (1 6 11 17 22 27))
          (lambda (_op-i _op _B _emit! _nd!) (set! df-post (fx+ df-post 1))))
        ;; 2. Trigger sync (simulating attaching/detaching logit-entropy-sensor / superstage after DFlash install)
        (c4-rewriter-stack-set-superstage! stk tenc #f)
        (c4-rewriter-stack-sync! stk tenc)
        ;; 3. Run pre-submit and post-op hooks: BOTH must fire exactly ONCE (never 0, never 2!)
        (graph-tape-run-pre-submit! tenc 0 1 51 0 #f 0)
        (let ((po (graph-tape-encoder-post-op-hook tenc)))
          (check (pair? po) => #t)
          ((cdr po) 0 '#u32() 51 void void))
        (check ext-pre => 1)
        (check df-pre  => 1)
        (check df-post => 1)
        (check last-B  => 51)))

    (test-case "Warm-cache Turn 2+ prefill with preserved pre-submit hook grounds full prompt (refuting ctx=1 wipe)"
      ;; Warm-cache hit: `tap-rows-min = 0, tap-rows-max = 0`, while surviving `dflash-tap-rows`
      ;; recorded `last-tap-rows = dflash-tap-grid-rows(51, 448) = 51`.
      (for-each
        (lambda (B)
          (let ((lt (dflash-tap-grid-rows B 448)))
            (let-values (((tmin tmax) (dflash-effective-chunk-tap-bounds 0 0 lt)))
              (check tmin => B)
              (check tmax => B)
              (let-values (((nb nc r0 gn reb?) (dflash-chunk-ground-plan 0 0 0 B B tmin tmax 16 1024)))
                (check nb => 0)
                (check nc => B)
                (check r0 => 0)
                (check gn => B)
                (check reb? => #f)))))
        '(51 128 256))
      ;; Historical bug counterexample: wiped pre-submit leaves `last-tap-rows = 0` -> `ground_n = 0`!
      (let-values (((tmin tmax) (dflash-effective-chunk-tap-bounds 0 0 0)))
        (let-values (((_nb _nc _r0 gn _reb?) (dflash-chunk-ground-plan 0 0 0 51 51 tmin tmax 16 1024)))
          (check gn => 0))))))
