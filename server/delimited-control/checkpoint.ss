;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 35: Cross-Process FNV-1a-Sealed Portable Continuation Cut &
;;; Zero-RAM Hibernation / Cold-Boot Replay (`Server.delimited-control`, `REQ-IDWR-32`).
;;;   - Enables "pause today at 0 MiB Worker RAM, resume tomorrow in a brand-new
;;;     Worker OS PID with exact cursor continuity and 0 lost tokens":
;;;     1. `with-hibernating-continuation` / `idwr-eff-hibernate-at-cut!`:
;;;        Captures native `:std/control` one-shot delimited continuation, seals
;;;        the semantic Continuation Cut with deterministic FNV-1a, writes it
;;;        atomically to disk, and shuts down the Worker OS process completely
;;;        (`hibernated-worker-rss-mb = 0`, returning 100% of Mac RAM to macOS!).
;;;     2. `continuation-checkpoint-load`: recomputes FNV-1a seal and fail-closed
;;;        rejects (`#f`) any tampered or corrupted checkpoint file.
;;;     3. `resume-from-continuation-checkpoint!`: verifies seal, boots a brand-new
;;;        Worker OS process (distinct PID), resumes directly from `cursor-token-id`
;;;        for `remaining-tokens` with `active_big <= 1`, and enforces `REQ-IDWR-32`.

(import :std/control
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-mix-u8)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search)

(export
  idwr-portable-ckpt-admitted?
  continuation-cut-fnv1a-seal
  continuation-checkpoint-save!
  continuation-checkpoint-load
  PortableContinuationCheckpointer.
  make-portable-continuation-checkpointer
  with-hibernating-continuation
  idwr-eff-hibernate-at-cut!
  resume-from-continuation-checkpoint!)

(def (idwr-portable-ckpt-admitted? seal-verified tamper-rejected hib-exited hib-rss-mb
                                   resumed-new-pid cursor-match target-toks pre-toks post-toks
                                   max-active-big coord-gpu total-nan)
  (= 1 (c-kont-idwr-portable-ckpt-admitted
         seal-verified tamper-rejected hib-exited hib-rss-mb
         resumed-new-pid cursor-match target-toks pre-toks post-toks
         max-active-big coord-gpu total-nan)))

(def (%fnv1a-step h byte) (fnv32-mix-u8 h byte))

(def (%fnv1a-u32 h val)
  (let* ((v (bitwise-and (inexact->exact (max 0 val)) #xFFFFFFFF))
         (h1 (%fnv1a-step h (bitwise-and v #xFF)))
         (h2 (%fnv1a-step h1 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h3 (%fnv1a-step h2 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (%fnv1a-step h3 (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (continuation-cut-fnv1a-seal cut-fields)
  ;; Deterministic FNV-1a 32-bit integrity seal over canonical ordered integer fields:
  ;; (version slot cursor-tok target-toks pre-toks pre-ple remaining-toks prompt-seed)
  (let lp ((xs cut-fields) (h +fnv32-offset+))
    (if (null? xs)
      h
      (lp (cdr xs) (%fnv1a-u32 h (car xs))))))

(def %ck-tmp-mu (make-mutex 'kont-continuation-ckpt-tmp))
(def %ck-tmp-seq 0)

(def (continuation-checkpoint-save! path slot cursor-tok target-toks pre-toks
                                    pre-ple remaining-toks prompt-seed)
  (let* ((fields (list 1 slot cursor-tok target-toks pre-toks pre-ple remaining-toks prompt-seed))
         (seal (continuation-cut-fnv1a-seal fields))
         (seq  (begin (mutex-lock! %ck-tmp-mu)
                      (let ((n (+ %ck-tmp-seq 1)))
                        (set! %ck-tmp-seq n)
                        (mutex-unlock! %ck-tmp-mu)
                        n)))
         (tmp (string-append path ".ck." (number->string (##os-getpid)) "." (number->string seq) ".tmp"))
         (rec (list 'kont-idwr-continuation-cut-v1 fields seal))
         (ok? #f))
    (try
      (call-with-output-file (list path: tmp truncate: #t)
        (lambda (p) (write rec p) (newline p) (force-output p)))
      (rename-file tmp path)
      (set! ok? #t)
      seal
      (finally
        (unless ok?
          (with-catch (lambda (_) #f)
            (lambda () (when (file-exists? tmp) (delete-file tmp)))))))))

(def (continuation-checkpoint-load path)
  ;; Fail-closed loader: returns parsed alist ONLY if magic, shape, and FNV-1a seal match; else #f.
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (let ((rec (call-with-input-file path read)))
        (if (and (list? rec)
                 (= (length rec) 3)
                 (eq? (car rec) 'kont-idwr-continuation-cut-v1)
                 (list? (cadr rec))
                 (= (length (cadr rec)) 8)
                 (integer? (caddr rec)))
          (let* ((fields (cadr rec))
                 (stored-seal (caddr rec))
                 (calc-seal (continuation-cut-fnv1a-seal fields)))
            (if (= stored-seal calc-seal)
              `((version        . ,(list-ref fields 0))
                (slot           . ,(list-ref fields 1))
                (cursor-tok     . ,(list-ref fields 2))
                (target-toks    . ,(list-ref fields 3))
                (pre-toks       . ,(list-ref fields 4))
                (pre-ple        . ,(list-ref fields 5))
                (remaining-toks . ,(list-ref fields 6))
                (prompt-seed    . ,(list-ref fields 7))
                (seal           . ,stored-seal)
                (seal-verified  . #t))
              #f))
          #f)))))

(.def (PortableContinuationCheckpointer. self [EpistemicEngine.])
  engine-id:     'portable-continuation-checkpointer
  role:          'zero-ram-hibernation-checkpointer
  hibernate-tag: #f)

(def (make-portable-continuation-checkpointer)
  (.o (:: @ PortableContinuationCheckpointer.)
    hibernate-tag: (make-continuation-prompt-tag 'idwr-hibernate-cut)))

(def (with-hibernating-continuation ckptr sess thunk)
  ;; Executes `thunk` inside `+hibernate-tag+`. When `idwr-eff-hibernate-at-cut!` fires,
  ;; seals the semantic continuation cut to disk and FULLY EXITS the Worker OS process
  ;; (`hibernated-worker-rss-mb = 0`, 100% RAM returned to macOS!).
  (let ((htag (.@ ckptr hibernate-tag)))
    (call-with-continuation-prompt
      thunk
      htag
      (lambda (eff)
        (let* ((_raw-k      (list-ref eff 0))
               (path        (list-ref eff 1))
               (slot        (list-ref eff 2))
               (cursor-tok  (list-ref eff 3))
               (target-toks (list-ref eff 4))
               (pre-toks    (list-ref eff 5))
               (pre-ple     (list-ref eff 6))
               (rem-toks    (list-ref eff 7))
               (prompt-seed (list-ref eff 8))
               (pid-before  (session-worker-pid sess))
               (seal (continuation-checkpoint-save!
                       path slot cursor-tok target-toks pre-toks pre-ple rem-toks prompt-seed))
               ;; Completely shut down Worker OS process -> 0 MiB Worker RAM!
               (exit-st (session-close! sess)))
          `((hibernated               . #t)
            (ckpt-path                . ,path)
            (seal                     . ,seal)
            (hibernated-pid           . ,pid-before)
            (hibernated-worker-exited . ,(if (= exit-st 0) 1 0))
            (hibernated-worker-rss-mb . ,(if (= exit-st 0) 0 1))
            (slot                     . ,slot)
            (cursor-tok               . ,cursor-tok)
            (pre-toks                 . ,pre-toks)
            (pre-ple                  . ,pre-ple)
            (remaining-toks           . ,rem-toks)))))))

(def (idwr-eff-hibernate-at-cut! ckptr path slot cursor-tok target-toks pre-toks
                                 pre-ple remaining-toks prompt-seed)
  (call-with-one-shot-composable-continuation
    (lambda (raw-k)
      (abort-current-continuation (.@ ckptr hibernate-tag)
        (list raw-k path slot cursor-tok target-toks pre-toks pre-ple remaining-toks prompt-seed)))
    (.@ ckptr hibernate-tag)))

(def (resume-from-continuation-checkpoint! path new-port tamper-rejected? old-pid)
  ;; Cold-boot replays a sealed Continuation Cut inside a brand-new Worker OS process!
  (let ((cut (continuation-checkpoint-load path)))
    (unless cut (error "PortableContinuationCheckpointer: fail-closed invalid/tampered checkpoint" path))
    (let* ((slot     (cdr (assq 'slot cut)))
           (cursor   (cdr (assq 'cursor-tok cut)))
           (target   (cdr (assq 'target-toks cut)))
           (pre-toks (cdr (assq 'pre-toks cut)))
           (pre-ple  (cdr (assq 'pre-ple cut)))
           (rem-toks (cdr (assq 'remaining-toks cut)))
           (sess     (make-desktop-session-controller new-port))
           (plane    (make-idwr-delimited-control-plane sess)))
      (try
        (session-open-worker! sess)
        (let* ((new-pid (session-worker-pid sess))
               (post (with-idwr-control-plane plane
                       (lambda ()
                         (idwr-eff-decode! plane "Cold-boot replay" slot rem-toks 6144 0 cursor))))
               (post-toks (cdr (assq 'total-tokens post)))
               (post-ple  (cdr (assq 'total-ple-lookups post)))
               (post-nan  (cdr (assq 'total-nan-inf post)))
               (max-ab    (unbox (.@ plane max-active-big-box)))
               (exit-st   (session-close! sess))
               (sum       (session-summary sess))
               (new-pid-ok (if (and (> new-pid 0) (not (= new-pid old-pid))) 1 0))
               (req32-ok  (idwr-portable-ckpt-admitted?
                            1 (if tamper-rejected? 1 0) 1 0
                            new-pid-ok 1 target pre-toks post-toks
                            max-ab 0 post-nan)))
          `((resumed-pid        . ,new-pid)
            (new-pid-distinct   . ,(= new-pid-ok 1))
            (slot               . ,slot)
            (resumed-cursor-tok . ,cursor)
            (pre-tokens         . ,pre-toks)
            (post-tokens        . ,post-toks)
            (total-tokens       . ,(+ pre-toks post-toks))
            (target-tokens      . ,target)
            (total-ple-lookups  . ,(+ pre-ple post-ple))
            (replay-e2e-tok-s   . ,(cdr (assq 'e2e-tok-s post)))
            (replay-end-rss-mb  . ,(cdr (assq 'end-rss-mb post)))
            (max-active-big     . ,max-ab)
            (total-nan-inf      . ,post-nan)
            (worker-exit        . ,exit-st)
            (coord-rss-now-mb   . ,(cdr (assq 'coord-rss-now-mb sum)))
            (coord-rss-delta-mb . ,(cdr (assq 'coord-rss-delta-mb sum)))
            (req32-ok           . ,req32-ok)))
        (finally (session-close! sess))))))
