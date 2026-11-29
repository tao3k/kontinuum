;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase F Coalesced Multi-Request 0-ULP Speculative Verification Wave
;;; (Quint Spec #10 `concurrent_spec_batch.qnt`, Lean 4 Theorem 37
;;; `coalesced_multi_req_spec_verify_equivalence`).
;;;
;;; Combines R >= 2 concurrent single-branch speculative requests into ONE
;;; GPU forward batch (`kont_spec_wave_exec`), amortizing both weight reads
;;; and E1 Lineage-Coalesced FlashGQA shared repo-spine KV reads simultaneously
;;; while preserving independent O(1) COW commit and 0-ULP logits parity.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/serve-types
        :kontinuum-serve/spec-pipeline
        :kontinuum-serve/mode-selector)

(export run-coalesced-spec-wave!
        dispatch-decode-wave!
        coalesced-spec-waves-count
        coalesced-spec-reqs-count)

(def *coalesced-spec-waves* (make-atomic-fxbox 0))
(def *coalesced-spec-reqs* (make-atomic-fxbox 0))
(def *wave-max-reqs* 64)
(def *wave-max-w* 15)
(def *shared-spec-wave* #f)
(def *shared-draft-buf* (make-s32vector 16 0))
(def *shared-out-toks* (make-s32vector (* 64 16) 0))
(def *shared-out-cnts* (make-u32vector 64 0))
(def *shared-out-hashes* (make-u64vector (* 64 16) 0))

(def (coalesced-spec-waves-count)
  => :fixnum
  (atomic-fxbox-ref *coalesced-spec-waves* (memory-order acquire)))

(def (coalesced-spec-reqs-count)
  => :fixnum
  (atomic-fxbox-ref *coalesced-spec-reqs* (memory-order acquire)))

(def (ensure-spec-wave!)
  (unless *shared-spec-wave*
    (set! *shared-spec-wave* (c-kont-spec-wave-create *wave-max-reqs* *wave-max-w*)))
  *shared-spec-wave*)

;; Per-request staged metadata for one coalesced speculative wave.
(defstruct wave-entry
  ((req          :- gen-req)
   (ctrl         :? spec-phase-ctrl)
   (struct-trig? :- :boolean)
   (assigned-w   :- :fixnum)
   (draft-len    :- :fixnum)
   (v-share-ms   :- :flonum))
  final: #t)

(def (update-adaptive-ctrl! (r : gen-req) (ctrl :? spec-phase-ctrl)
                            (struct-trig? : :boolean) (dlen : :fixnum)
                            (acc : :fixnum) (draft-hits : :fixnum) (v-ms : :flonum))
  => :void
  (when ctrl
    (using ((req r :- gen-req)
            (c ctrl :- spec-phase-ctrl))
      (if (fx= dlen 0)
        (set! c.t1-ewma-ms (if (<= c.t1-ewma-ms 0.0) v-ms (+ (* 0.75 c.t1-ewma-ms) (* 0.25 v-ms))))
        (begin
          (set! c.tw-ewma-ms (if (<= c.tw-ewma-ms 0.0) v-ms (+ (* 0.75 c.tw-ewma-ms) (* 0.25 v-ms))))
          (let ((next-ewma (fxquotient (fx+ (fx* req.spec-ewma-milli 3) (fx* acc 1000)) 4)))
            (set! req.spec-ewma-milli next-ewma)
            (if (fx> draft-hits 0)
              (begin
                (set! req.spec-miss-streak 0)
                (set! c.hit-streak (fx+ c.hit-streak 1))
                (when c.had-throttle?
                  (set! c.reentry-accepts (fx+ c.reentry-accepts 1)))
                (let ((new-w (cond
                              ((or (fx>= draft-hits 3)
                                   (and (fx>= c.hit-streak 2) struct-trig?))
                               6)
                              ((fx< c.eff-w 4) 4)
                              (else c.eff-w))))
                  (when (not (fx= new-w c.eff-w))
                    (set! c.eff-w new-w)
                    (set! c.phase-switches (fx+ c.phase-switches 1)))))
              (begin
                (set! c.hit-streak 0)
                (set! req.spec-miss-streak (fx+ req.spec-miss-streak 1))
                (let ((cost-heavy? (and (> c.t1-ewma-ms 0.0)
                                        (> c.tw-ewma-ms (* 1.15 c.t1-ewma-ms)))))
                  (cond
                   ((fx= req.spec-miss-streak 1)
                    (let ((drop-w (if (fx>= next-ewma 2000) 4 2)))
                      (when (fx> c.eff-w drop-w)
                        (set! c.eff-w drop-w)
                        (set! c.phase-switches (fx+ c.phase-switches 1)))))
                   ((fx= req.spec-miss-streak 2)
                    (set! c.eff-w 2)
                    (when (or cost-heavy? (fx< next-ewma req.adaptive-cutoff) (fx< next-ewma 2200))
                      (set! req.spec-cooldown 2)
                      (set! c.phase-switches (fx+ c.phase-switches 1))))
                   (else
                    (set! req.spec-miss-streak 3)
                    (set! req.spec-cooldown 3)
                    (set! c.phase-switches (fx+ c.phase-switches 1)))))))))))))

(def (remove-req-eq (target : gen-req) (xs : :list))
  => :list
  (let lp ((cur xs :- :list) (acc '() :- :list))
    => :list
    (if (null? cur)
      (reverse acc)
      (let ((h (car cur)))
        (lp (cdr cur) (if (eq? h target) acc (cons h acc)))))))

;; Executes one sub-wave of `req-w-triples` (`#(req assigned-w staged-idx)`) in ONE GPU batch.
;; When `staged-drafts` is provided and `staged-idx >= 0`, consumes zero-waste pre-staged drafts directly!
(def (exec-coalesced-subwave! (st : server-state) (req-w-items : :list)
                              (active : :list) (eos : :fixnum)
                              (finish-fn : :procedure)
                              (staged-drafts :? :s32vector))
  => :list
  (using (s st :- server-state)
    (let* ((wave (ensure-spec-wave!))
           (t-cpu0 (now-s))
           (out-stride (fx+ *wave-max-w* 1)))
      (c-kont-spec-wave-reset wave)
      ;; Stage proposals and push each live request into `wave` with its assigned `w_r`.
      (let stage-lp ((xs req-w-items :- :list) (entries-rev '() :- :list) (cur-active active :- :list)
                     (need-hash? #f :- :boolean) (wave-rows 0 :- :fixnum))
        => :list
        (if (pair? xs)
          (let* ((item (car xs))
                 (req-obj (:- (vector-ref item 0) gen-req))
                 (assigned-w (:- (vector-ref item 1) :fixnum))
                 (staged-idx (:- (vector-ref item 2) :fixnum)))
            (using (r req-obj :- gen-req)
              (let ((cur-pos (fx+ r.plen r.decode-step -1)))
                (cond
                 ((req-cancelled-now? r)
                  (finish-fn s r 'cancelled)
                  (stage-lp (cdr xs) entries-rev (remove-req-eq r cur-active) need-hash? wave-rows))
                 ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
                  (finish-fn s r 'timeout)
                  (stage-lp (cdr xs) entries-rev (remove-req-eq r cur-active) need-hash? wave-rows))
                 ((or (fx>= cur-pos s.max-seq-len) (not r.seq))
                  (finish-fn s r 'length)
                  (stage-lp (cdr xs) entries-rev (remove-req-eq r cur-active) need-hash? wave-rows))
                 (else
                  (let* ((rem-room (fx- s.max-seq-len cur-pos 1))
                         (rem-gen (fx- r.max-tokens r.decode-step 1))
                         (rem-cap (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))
                         (use-pre? (and staged-drafts (fx>= staged-idx 0)))
                         (adaptive-on? (and (not use-pre?) (fx> r.adaptive-cutoff 0) (fx>= r.speculative-w 0)))
                         (ctrl (and adaptive-on? (get-or-init-spec-ctrl! r.id assigned-w)))
                         (last-piece (if adaptive-on? (c-kont-tok-decode-piece s.tok r.last-tok) ""))
                         (struct-trig? (and adaptive-on? (structural-trigger-piece? last-piece)))
                         (json-anchor? (and adaptive-on? (hard-json-anchor-piece? last-piece))))
                    (when (and ctrl (fx> r.spec-cooldown 0) json-anchor?)
                      (using (c ctrl :- spec-phase-ctrl)
                        (when c.had-throttle?
                          (set! r.spec-cooldown 0)
                          (set! c.eff-w 4)
                          (set! c.phase-switches (fx+ c.phase-switches 1)))))
                    (let* ((throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
                           (target-w (if ctrl
                                       (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                                       assigned-w))
                           (max-w (fxmin (fxmin (fxmax 0 target-w) *wave-max-w*) rem-cap))
                           (dlen
                            (cond
                             (use-pre? max-w)
                             ((or (fx<= max-w 0) throttled?)
                              (when throttled?
                                (set! r.spec-cooldown (fx- r.spec-cooldown 1))
                                (set! r.spec-throttled (fx+ r.spec-throttled 1))
                                (atomic-fxbox-fetch-add! s.spec-throttled-t 1 (memory-order relaxed))
                                (when ctrl
                                  (using (c ctrl :- spec-phase-ctrl)
                                    (set! c.had-throttle? #t))))
                              0)
                             (else
                              (let ((t-p0 (now-s))
                                    (lkey (req-lineage-key r)))
                                (let-values (((hist hlen) (get-req-history-s32! r)))
                                  (let* ((nw (if (> lkey 0)
                                               (c-kont-lineage-pool-propose-ngram-s32
                                                 (ensure-lineage-pool!) lkey hist hlen max-w 2 *shared-draft-buf*)
                                               (c-kont-spec-propose-ngram-s32
                                                 hist hlen max-w 2 *shared-draft-buf*)))
                                         (prop-us (* (- (now-s) t-p0) 1000000.0)))
                                    (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                                    (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                                    nw))))))
                           (rc (cond
                                ((and use-pre? r.bitset)
                                 (c-kont-spec-wave-push-off-masked-s32
                                   wave r.seq cur-pos r.last-tok staged-drafts (fx* staged-idx 16) dlen r.bitset))
                                (use-pre?
                                 (c-kont-spec-wave-push-off-s32
                                   wave r.seq cur-pos r.last-tok staged-drafts (fx* staged-idx 16) dlen))
                                (r.bitset
                                 (c-kont-spec-wave-push-masked-s32
                                   wave r.seq cur-pos r.last-tok *shared-draft-buf* dlen r.bitset))
                                (else
                                 (c-kont-spec-wave-push-s32
                                   wave r.seq cur-pos r.last-tok *shared-draft-buf* dlen)))))
                      (if (fx< rc 0)
                        (begin
                          (finish-fn s r 'oom)
                          (stage-lp (cdr xs) entries-rev (remove-req-eq r cur-active) need-hash? wave-rows))
                        (stage-lp (cdr xs)
                                  (cons (make-wave-entry r ctrl struct-trig? assigned-w dlen 0.0) entries-rev)
                                  cur-active
                                  (or need-hash? r.verify-logits?)
                                  (fx+ wave-rows (fx+ 1 dlen)))))))))))
          ;; Execute ONE coalesced GPU batch for all staged entries!
          (let* ((entries (reverse entries-rev))
                 (n-staged (length entries)))
            (if (fx= n-staged 0)
              cur-active
              (let* ((t-gpu0 (now-s))
                     (cpu-pre-ms (* (- t-gpu0 t-cpu0) 1000.0))
                     (ran (c-kont-spec-wave-exec-s32
                            wave s.engine s.bctx 1 (if need-hash? 1 0)
                            *shared-out-toks* *shared-out-cnts* *shared-out-hashes*))
                     (t-gpu1 (now-s))
                     (v-ms (* (- t-gpu1 t-gpu0) 1000.0)))
                (when (fx>= n-staged 2)
                  (atomic-fxbox-fetch-add! *coalesced-spec-waves* 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! *coalesced-spec-reqs* n-staged (memory-order relaxed)))
                (if (not (fx= ran n-staged))
                  (let oom-lp ((es entries :- :list) (act cur-active :- :list))
                    => :list
                    (if (null? es) act
                      (let ((r (wave-entry-req (car es))))
                        (finish-fn s r 'oom)
                        (oom-lp (cdr es) (remove-req-eq r act)))))
                  (let commit-outer ((idx 0 :- :fixnum) (es entries :- :list) (act cur-active :- :list))
                    => :list
                    (if (null? es)
                      act
                      (using ((e (car es) :- wave-entry)
                              (r e.req :- gen-req))
                        (let* ((t-post0 (now-s))
                               (acc (u32vector-ref *shared-out-cnts* idx))
                               (base (fx* idx out-stride))
                               (draft-hits (fxmax 0 (fx- acc 1))))
                          (set! r.cpu-sched-ms (+ r.cpu-sched-ms (/ cpu-pre-ms (exact->inexact n-staged))))
                          (set! r.spec-verify-ms (+ r.spec-verify-ms v-ms))
                          (set! r.decode-ms (+ r.decode-ms v-ms))
                          (cond
                           ((fx<= acc 0)
                            (finish-fn s r 'oom)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           ((req-cancelled-now? r)
                            (finish-fn s r 'cancelled)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
                            (finish-fn s r 'timeout)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           (else
                            (when (and (fx> e.draft-len 0) (fx< draft-hits e.draft-len))
                              (set! r.spec-rejects (fx+ r.spec-rejects 1)))
                            (set! r.spec-passes (fx+ r.spec-passes 1))
                            (set! r.spec-drafted (fx+ r.spec-drafted e.draft-len))
                            (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
                            (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
                            (atomic-fxbox-fetch-add! s.spec-drafted-t e.draft-len (memory-order relaxed))
                            (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
                            (update-adaptive-ctrl! r e.ctrl e.struct-trig? e.draft-len acc draft-hits v-ms)
                            (record-wave-feedback! r e.assigned-w e.draft-len acc wave-rows v-ms)
                            (let* ((prev-step r.decode-step)
                                   (st-sym
                                    (let tok-lp ((i 0 :- :fixnum))
                                      => :symbol
                                      (if (fx>= i acc)
                                        'continue
                                        (let ((nt (s32vector-ref *shared-out-toks* (fx+ base i))))
                                          (if (fx= nt eos)
                                            'stop
                                            (begin
                                              (when r.verify-logits?
                                                (set! r.logits-chain
                                                      (fnv64-chain r.logits-chain
                                                                   (u64vector-ref *shared-out-hashes* (fx+ base i)))))
                                              (set! r.gen-ids (cons nt r.gen-ids))
                                              (set! r.last-tok nt)
                                              (set! r.decode-step (fx+ r.decode-step 1))
                                              (when r.stream?
                                                (smp-post-emit-token! s r nt))
                                              (if (fx>= r.decode-step r.max-tokens)
                                                'length
                                                (tok-lp (fx+ i 1))))))))))
                              ;; Mid-wave sibling publication across multi-agent waves (strictly verified tokens!).
                              (when (and (eq? st-sym 'continue)
                                         (fx>= n-staged 2)
                                         (fx> (fxquotient r.decode-step 16) (fxquotient prev-step 16)))
                                (publish-recent-verified-slice! r 16))
                              (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                              (if (eq? st-sym 'continue)
                                (commit-outer (fx+ idx 1) (cdr es) act)
                                (begin
                                  (finish-fn s r st-sym)
                                  (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act))))))))))))))))))))

;; Partition `#(req assigned-w staged-idx)` items into minimal GPU waves fitting `gpu-batch`.
(def (exec-packed-wave-pairs! (st : server-state) (items : :list)
                              (active : :list) (eos : :fixnum)
                              (finish-fn : :procedure)
                              (staged-drafts :? :s32vector))
  => :list
  (using (s st :- server-state)
    (let ((gpu-batch (fxmax s.max-batch s.prefill-chunk)))
      (let wave-lp ((rem items :- :list) (act active :- :list))
        => :list
        (if (null? rem)
          act
          (let pack-lp ((xs rem :- :list) (grp-rev '() :- :list) (rows 0 :- :fixnum) (cnt 0 :- :fixnum))
            => :list
            (if (null? xs)
              (exec-coalesced-subwave! s (reverse grp-rev) act eos finish-fn staged-drafts)
              (let* ((item (car xs))
                     (wi (:- (vector-ref item 1) :fixnum))
                     (need (fx+ 1 (fxmin *wave-max-w* (fxmax 0 wi)))))
                (if (and (fx> cnt 0)
                         (or (fx> (fx+ rows need) gpu-batch)
                             (fx>= cnt *wave-max-reqs*)))
                  (let ((act-next (exec-coalesced-subwave! s (reverse grp-rev) act eos finish-fn staged-drafts)))
                    (wave-lp xs act-next))
                  (pack-lp (cdr xs) (cons item grp-rev) (fx+ rows need) (fx+ cnt 1)))))))))))

;; Backward-compatible Phase F entry point for explicit fixed speculative lists.
(def (run-coalesced-spec-wave! (st : server-state) (spec-cands : :list)
                               (active : :list) (eos : :fixnum)
                               (finish-fn : :procedure))
  => :list
  (if (null? spec-cands)
    active
    (let ((single-rev '())
          (multi-rev '()))
      (for-each
        (lambda ((r :- gen-req))
          (if (fx> r.spec-branches 1)
            (set! multi-rev (cons r multi-rev))
            (set! single-rev (cons (vector r (fxmax 0 r.speculative-w) -1) single-rev))))
        spec-cands)
      (let* ((singles (reverse single-rev))
             (multis (reverse multi-rev))
             (direct-list (if (fx<= (length singles) 1)
                            (append multis (map (lambda (v) (vector-ref v 0)) singles))
                            multis))
             (batch-items (if (fx> (length singles) 1) singles '()))
             (act1
              (let lp ((xs direct-list :- :list) (act active :- :list))
                => :list
                (if (null? xs)
                  act
                  (let* ((r (car xs))
                         (st-sym (run-speculative-decode-step! st r eos)))
                    (if (eq? st-sym 'continue)
                      (lp (cdr xs) act)
                      (begin
                        (finish-fn st r st-sym)
                        (lp (cdr xs) (remove-req-eq r act)))))))))
        (exec-packed-wave-pairs! st batch-items act1 eos finish-fn #f)))))

;; Phase G Unified Cost-Driven Wave Dispatcher (`M0_plain`, `M1_lineage`, `M2_spec`, `M3_coalesced_spec`):
;; Evaluates ALL post-prefill non-contract ready requests jointly via `select-wave-plan!`:
;;   - Pure `M0/M1` (all `w_r == 0`) routes directly to zero-overhead `stage-decode-fn`.
;;   - `M2/M3` (including heterogeneous mixes of `w_r > 0` and `w_r = 0`) executes in ONE
;;     coalesced GPU wave via `exec-packed-wave-pairs!`, avoiding double weight reads.
(def (dispatch-decode-wave! (st : server-state) (ready : :list) (pf-active? : :boolean)
                            (active : :list) (eos : :fixnum)
                            (finish-fn : :procedure) (stage-decode-fn : :procedure))
  => :list
  (cond
   ((null? ready) active)
   (pf-active?
    (stage-decode-fn ready)
    active)
   (else
    (let ((direct-rev '())
          (multi-rev '())
          (elig-rev '()))
      (for-each
        (lambda ((r :- gen-req))
          (cond
           ((or (fx< r.prefill-pos r.plen) r.contract)
            (set! direct-rev (cons r direct-rev)))
           ((and (fx> r.spec-branches 1) (fx> r.speculative-w 0))
            (set! multi-rev (cons r multi-rev)))
           (else
            (set! elig-rev (cons r elig-rev)))))
        ready)
      (let* ((direct-norm (reverse direct-rev))
             (multis (reverse multi-rev))
             (elig (reverse elig-rev))
             ;; 1. Run multi-branch tree candidates via tree verifier.
             (act1
              (let lp ((xs multis :- :list) (act active :- :list))
                => :list
                (if (null? xs)
                  act
                  (let* ((r (car xs))
                         (st-sym (run-speculative-decode-step! st r eos)))
                    (if (eq? st-sym 'continue)
                      (lp (cdr xs) act)
                      (begin
                        (finish-fn st r st-sym)
                        (lp (cdr xs) (remove-req-eq r act)))))))))
        ;; 2. Jointly select wave execution mode & per-request `w_r` over `elig`.
        (if (null? elig)
          (begin
            (when (pair? direct-norm) (stage-decode-fn direct-norm))
            act1)
          (let ((plan (select-wave-plan! st elig)))
            (using (p plan :- wave-plan)
              (if (not p.use-spec?)
                ;; M0/M1: Zero scratch-fork overhead via async `stage-decode-fn`.
                (begin
                  (stage-decode-fn (append direct-norm elig))
                  act1)
                ;; M2/M3: Heterogeneous coalesced speculative wave (`sum(1+w_r)`).
                (let* ((n (length elig))
                       (first-r (car elig))
                       (use-single-fast?
                        (and (fx= n 1)
                             (using (fr first-r :- gen-req) (fx> fr.speculative-w 0))))
                       (act2
                        (if use-single-fast?
                          (let ((st-sym (run-speculative-decode-step! st first-r eos)))
                            (if (eq? st-sym 'continue)
                              act1
                              (begin
                                (finish-fn st first-r st-sym)
                                (remove-req-eq first-r act1))))
                          (let ((items
                                 (let mk ((xs elig :- :list) (i 0 :- :fixnum) (acc '() :- :list))
                                   => :list
                                   (if (null? xs)
                                     (reverse acc)
                                     (let ((rq (car xs)))
                                       (mk (cdr xs) (fx+ i 1)
                                           (cons (vector rq (vector-ref p.w-vec i)
                                                         (if (and p.pre-staged?
                                                                  (using (rr rq :- gen-req) (fx= rr.speculative-w +mode-auto+)))
                                                           i -1))
                                                 acc)))))))
                            (exec-packed-wave-pairs! st items act1 eos finish-fn p.staged-drafts)))))
                  (when (pair? direct-norm)
                    (stage-decode-fn direct-norm))
                  act2))))))))))
