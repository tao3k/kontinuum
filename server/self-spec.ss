;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave B2 Zero-Extra-RAM Self-Speculation & SRFI-226 Entropy/Margin Dynamic
;;; Depth Controller for `kontinuum-serve` (`server/self-spec.ss`).
;;;   - Mode `"looped"`: Hybrid ADR-0043 Lineage n-gram + lossless T=1 -> T=target
;;;     self-speculation (`kont_engine_looped_self_spec_step`) with 0 extra weight RAM.
;;;   - Mode `"dynamic"`: SRFI-226 confidence-gated T=1 <-> T=target dynamic depth
;;;     escalation (`kont_engine_dynamic_depth_step`) with O(1) COW rollback.
;;; Strictly ZERO `Any` / `:t` types and zero blocking sleep loops.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/spec-pipeline)

(export configure-self-spec!
        self-spec-mode
        self-spec-active-for-req?
        run-self-spec-step!
        self-spec-health-payload
        self-spec-metrics)

(def %self-spec-mode "off")
(def %self-spec-margin 1.5)
(def %self-spec-prob 0.70)
(def %self-spec-window 1)
(def %self-spec-target-passes 3)

(def %ss-waves (make-atomic-fxbox 0))
(def %ss-drafted (make-atomic-fxbox 0))
(def %ss-accepted (make-atomic-fxbox 0))
(def %ss-emitted (make-atomic-fxbox 0))
(def %dd-t1-toks (make-atomic-fxbox 0))
(def %dd-t3-toks (make-atomic-fxbox 0))
(def %dd-escalations (make-atomic-fxbox 0))

(def %ss-pf-buf (make-s32vector 16 0))
(def %ss-acc-buf (make-s32vector 18 0))
(def %ss-dr-u32 (make-u32vector 1 0))
(def %dd-meta-u32 (make-u32vector 2 0))
(def %dd-mg-f32 (make-f32vector 1 0.0))

(def (configure-self-spec! (mode : :string) (margin : :flonum) (prob : :flonum)
                           (window : :fixnum) (target-passes : :fixnum))
  => :void
  (set! %self-spec-mode mode)
  (set! %self-spec-margin margin)
  (set! %self-spec-prob prob)
  (set! %self-spec-window (fxmax 1 (fxmin 8 window)))
  (set! %self-spec-target-passes (fxmax 1 target-passes))
  (void))

(def (self-spec-mode)
  => :string
  %self-spec-mode)

(def (self-spec-enabled?)
  => :boolean
  (or (string=? %self-spec-mode "looped")
      (string=? %self-spec-mode "dynamic")))

(def (self-spec-active-for-req? (st : server-state) (req : gen-req))
  => :boolean
  (and (self-spec-enabled?)
       (using ((s st :- server-state)
               (r req :- gen-req))
         (and (fx>= r.prefill-pos r.plen)
              (not r.contract)
              (not r.dfa)
              (not r.bitset)
              (not (req-needs-host-sampler? r))
              (null? r.stop-seqs)
              (fx> (c-kont-model-loop-max-passes s.model) 1)))))

(def (commit-self-spec-tokens! (st : server-state) (req : gen-req)
                               (n-toks : :fixnum) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let lp ((i 0 :- :fixnum))
      => :symbol
      (if (fx>= i n-toks)
        'continue
        (let ((nt (s32vector-ref %ss-acc-buf i)))
          (if (fx= nt eos)
            'stop
            (begin
              (set! r.gen-ids (cons nt r.gen-ids))
              (set! r.last-tok nt)
              (set! r.decode-step (fx+ r.decode-step 1))
              (when r.stream?
                (smp-post-emit-token! s r nt))
              (if (fx>= r.decode-step r.max-tokens)
                'length
                (lp (fx+ i 1))))))))))

(def (run-self-spec-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((cur-pos (fx+ r.plen r.decode-step -1))
           (rem-room (fxmax 0 (fx- s.max-seq-len cur-pos 1)))
           (rem-gen (fxmax 0 (fx- r.max-tokens r.decode-step 1)))
           (rem-cap (fxmin rem-room rem-gen))
           (det s.deterministic-gemm))
      (cond
       ((req-cancelled-now? r) 'cancelled)
       ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
       ((or (fx>= cur-pos s.max-seq-len) (not r.seq)) 'length)
       ((string=? %self-spec-mode "dynamic")
        (let* ((win (fxmin %self-spec-window (fxmax 1 (fx+ rem-cap 1))))
               (t0 (now-s))
               (dn (c-kont-engine-dynamic-depth-s32
                     s.engine s.bctx r.seq cur-pos r.last-tok
                     %self-spec-target-passes win %self-spec-margin %self-spec-prob
                     det %ss-acc-buf %dd-meta-u32 %dd-mg-f32))
               (ms (* (- (now-s) t0) 1000.0)))
          (set! r.decode-ms (+ r.decode-ms ms))
          (if (fx< dn 1)
            'oom
            (let ((esc (u32vector-ref %dd-meta-u32 1)))
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted dn (memory-order relaxed))
              (if (fx> esc 0)
                (begin
                  (atomic-fxbox-fetch-add! %dd-escalations 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %dd-t3-toks dn (memory-order relaxed)))
                (atomic-fxbox-fetch-add! %dd-t1-toks dn (memory-order relaxed)))
              (let ((res (commit-self-spec-tokens! st req dn eos)))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                res)))))
       (else
        ;; Mode "looped": Hybrid Lineage n-gram + lossless T=1 -> T=target self-speculation.
        (let* ((max-w (fxmin (fxmax 1 %self-spec-window) rem-cap))
               (pf-len
                (if (fx> max-w 0)
                  (let-values (((hbuf hlen) (get-req-history-s32! r)))
                    (let ((lp (ensure-lineage-pool!))
                          (lkey (req-lineage-key r)))
                      (let ((n (c-kont-lineage-pool-propose-ngram-s32
                                 lp lkey hbuf hlen max-w 2 %ss-pf-buf)))
                        (if (fx> n 0) n 0))))
                  0))
               (t0 (now-s))
               (acc (c-kont-engine-looped-self-spec-s32
                      s.engine s.bctx r.seq cur-pos r.last-tok
                      1 (fxmin 3 max-w) %self-spec-margin
                      %ss-pf-buf pf-len det %ss-acc-buf %ss-dr-u32))
               (ms (* (- (now-s) t0) 1000.0)))
          (set! r.spec-verify-ms (+ r.spec-verify-ms ms))
          (if (fx< acc 1)
            'oom
            (let ((dr (u32vector-ref %ss-dr-u32 0))
                  (hits (fxmax 0 (fx- acc 1))))
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-drafted dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-accepted hits (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted acc (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t hits (memory-order relaxed))
              (let ((res (commit-self-spec-tokens! st req acc eos)))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                res)))))))))

(def (self-spec-health-payload model)
  (hash ("mode" %self-spec-mode)
        ("has_mtp_head" (and model (= (c-kont-model-has-mtp-head model) 1)))
        ("loop_passes" (if model (c-kont-model-loop-passes model) 1))
        ("loop_max_passes" (if model (c-kont-model-loop-max-passes model) 1))
        ("margin_thresh" %self-spec-margin)
        ("prob_thresh" %self-spec-prob)
        ("window" %self-spec-window)))

(def (self-spec-metrics)
  (hash ("mode" %self-spec-mode)
        ("waves" (atomic-fxbox-ref %ss-waves (memory-order acquire)))
        ("drafted_tokens" (atomic-fxbox-ref %ss-drafted (memory-order acquire)))
        ("accepted_tokens" (atomic-fxbox-ref %ss-accepted (memory-order acquire)))
        ("emitted_tokens" (atomic-fxbox-ref %ss-emitted (memory-order acquire)))
        ("dynamic_t1_tokens" (atomic-fxbox-ref %dd-t1-toks (memory-order acquire)))
        ("dynamic_t3_tokens" (atomic-fxbox-ref %dd-t3-toks (memory-order acquire)))
        ("dynamic_escalations" (atomic-fxbox-ref %dd-escalations (memory-order acquire)))))
