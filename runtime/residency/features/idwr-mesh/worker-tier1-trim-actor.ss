;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-tier1-trim-actor
;;;
;;; Worker-Resident Zero-Interference `Tier-1` Cross-Vocab Verifier (`WTC-1`) &
;;; Adaptive Async Strided Cold-Expert Trim Governor (`WTC-2`, `AFG-1/AFG-2`).
;;;
;;; Strictly isolated inside the multi-GB GPU worker OS process (zero GPU imports
;;; in Coordinator):
;;;   - Enforces Lean Law `WTC-1` before touching `mu` or GPU (and re-checks inside `mu`);
;;;   - Runs real `1`-TG `mg_lmhead_shortlist` `gpu-prog-verify-cross-vocab-sequence-aligned!`
;;;     on the resident `model-session`, then cleanly resets live KV (`live_kv_len == 0`,
;;;     `gpu_prog_pos == 0`, `kv_gen += 1`) so probe state can NEVER bleed into user turns;
;;;   - Lazily attaches a `qsm.cold-expert-trim-governor` (`stride-k = 2`, adaptive
;;;     `rss-soft-cap-mib` derived from host RAM, reusing existing `layer-prefetch-actor`)
;;;     and triggers non-blocking `MADV_DONTNEED` reclamation after `Tier-1` probes and
;;;     quiescent post-turn boundaries (`active_decode_wave? = #f`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-vm-pressure-level
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-graph model-session-encode-chat-tokens
                 model-session-encode-text model-session-decode-tokens->string
                 model-session-reset! model-session-prefill-delta!
                 model-session-next-piece!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder-last-lm-nb)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-prefetch-actor
                 pre-wired-expert-slab-driver-set-certificate!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-on-turn-reset!
                 c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-acknowledge-prefix-rewind!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/runtime/wavefront/layer-residency-pipeline
                 layer-prefetch-actor? layer-prefetch-actor-create layer-prefetch-actor-close!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-mu
                 full-rt-worker-ctx-c4-stack
                 full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len-set!
                 full-rt-worker-ctx-last-clean-pf-len-set!)
        "wave-session-runner.ss"
        "full-rt-rpc-client.ss")

(export
  full-rt-worker-ensure-cold-trim-governor!
  full-rt-worker-trigger-quiescent-cold-trim!
  full-rt-worker-cold-trim-stats
  full-rt-worker-release-cold-trim!
  full-rt-worker-handle-tier1-probe!)

(declare (block) (standard-bindings) (extended-bindings))

;; Holds `#(prog governor owned-actor-or-#f)` for the currently active GPU program.
(def %worker-cold-trim-box (make-atomic-box #f))

(def (%adaptive-worker-soft-cap-mib) => :fixnum
  (let* ((tel (host-os-detailed-memory-telemetry))
         (ram (fxmax 4096 (:- (host-memory-telemetry-total-ram-mib tel) :fixnum))))
    (fxmax 2048 (fxmin 8192 (fxquotient ram 4)))))

(def (full-rt-worker-ensure-cold-trim-governor! prog)
  (if (not prog)
    #f
    (let ((cur (atomic-box-ref %worker-cold-trim-box (memory-order acquire))))
      (if (and (vector? cur) (eq? (vector-ref cur 0) prog))
        (vector-ref cur 1)
        (let* ((pdrv      (pre-wired-expert-slab-driver-for-prog prog))
               (shared-a  (and pdrv (pre-wired-expert-slab-driver-prefetch-actor pdrv)))
               (owned-a   (if (layer-prefetch-actor? shared-a) #f (layer-prefetch-actor-create)))
               (eff-act   (or (and (layer-prefetch-actor? shared-a) shared-a) owned-a))
               (gov       (qsm.create-cold-expert-trim-governor
                            prog
                            trim-cadence: 1
                            rss-soft-cap-mib: (%adaptive-worker-soft-cap-mib)
                            stride-k: 2
                            prefetch-actor: eff-act))
               (prev      (atomic-box-swap! %worker-cold-trim-box
                                            (vector prog gov owned-a)
                                            (memory-order acquire-release))))
          (when (and (vector? prev) (layer-prefetch-actor? (vector-ref prev 2)))
            (with-catch void (lambda () (layer-prefetch-actor-close! (vector-ref prev 2)))))
          gov)))))

(def (full-rt-worker-trigger-quiescent-cold-trim! prog (verifies-added : :fixnum := 1))
  (let ((gov (full-rt-worker-ensure-cold-trim-governor! prog)))
    (if (qsm.cold-expert-trim-governor? gov)
      (qsm.cold-expert-trim-governor-after-harvest!
        (:- gov qsm.cold-expert-trim-governor)
        verifies-added: verifies-added
        active-decode-wave?: #f)
      #f)))

(def (full-rt-worker-cold-trim-stats)
  (let ((cur (atomic-box-ref %worker-cold-trim-box (memory-order acquire))))
    (if (and (vector? cur) (qsm.cold-expert-trim-governor? (vector-ref cur 1)))
      (qsm.cold-expert-trim-governor-stats (:- (vector-ref cur 1) qsm.cold-expert-trim-governor))
      #f)))

(def (full-rt-worker-release-cold-trim!) => :void
  (let ((prev (atomic-box-swap! %worker-cold-trim-box #f (memory-order acquire-release))))
    (when (vector? prev)
      (let ((gov (vector-ref prev 1))
            (own (vector-ref prev 2)))
        (when (qsm.cold-expert-trim-governor? gov)
          (with-catch void (lambda () (qsm.cold-expert-trim-governor-drain! (:- gov qsm.cold-expert-trim-governor)))))
        (when (layer-prefetch-actor? own)
          (with-catch void (lambda () (layer-prefetch-actor-close! own)))))))
  (void))

(def (%read-exact port (n : :fixnum))
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (fx= got n)
        buf
        (let ((k (host-port-read-subu8vector! buf got n port)))
          (if (or (not (fixnum? k)) (fx<= k 0)) #f (lp (fx+ got k))))))))

(def (%verdict-sym->code (s : :symbol)) => :fixnum
  (cond ((eq? s 'mount-zero-gpu) 1)
        ((eq? s 'tie-reanchor-one-wave) 2)
        ((eq? s 'slash-byzantine) 3)
        (else 0)))

(def (%alist-fx al (k : :symbol) (defv : :fixnum)) => :fixnum
  (let ((p (and (list? al) (assq k al))))
    (if (and p (fixnum? (cdr p))) (:- (cdr p) :fixnum) defv)))

(def (%alist-bool al (k : :symbol)) => :boolean
  (let ((p (and (list? al) (assq k al))))
    (and p (cdr p) #t)))

(def (%pack-probe-reply (seq : :fixnum) (st-code : :fixnum)
                        (vcode : :fixnum) (sc? : :boolean) (pfx-al : :fixnum)
                        (min-m : :fixnum) (ntot : :fixnum) (nchk : :fixnum)
                        (wsav : :fixnum) (ntgs : :fixnum) (tr-act : :fixnum)
                        trim-stats) => :u8vector
  (let* ((buf     (make-u8vector +full-rpc-frame-bytes+ 0))
         (is-moe? (%alist-bool trim-stats 'is-moe))
         (str-k   (fxmax 1 (fxmin 15 (%alist-fx trim-stats 'stride-k 2))))
         (n-spans (fxmax 0 (fxmin #xFFFF (%alist-fx trim-stats 'expert-span-count 0))))
         (w4      (bitwise-ior
                    (fxand vcode #xF)
                    (if sc? 16 0)
                    (fxarithmetic-shift-left (fxand pfx-al #x7) 5)
                    (fxarithmetic-shift-left (fxand tr-act #x7) 8)
                    (if is-moe? 2048 0)
                    (fxarithmetic-shift-left str-k 12)
                    (fxarithmetic-shift-left n-spans 16)))
         (biased  (fxmax 0 (fxmin 2000000 (fx+ qsm.+kgs4-margin-bias+ min-m)))))
    (u8-put-u32-le! buf 0  +full-rpc-magic+)
    (u8-put-u32-le! buf 4  +op-idwr-full-tier1-probe+)
    (u8-put-u32-le! buf 8  seq)
    (u8-put-u32-le! buf 12 st-code)
    (u8-put-u32-le! buf 16 w4)
    (u8-put-u32-le! buf 20 biased)
    (u8-put-u32-le! buf 24 (fxmax 0 ntot))
    (u8-put-u32-le! buf 28 (fxmax 0 nchk))
    (u8-put-u32-le! buf 32 (fxmax 0 wsav))
    (u8-put-u32-le! buf 36 (fxmax 0 ntgs))
    (u8-put-u32-le! buf 40 (fxmax 0 (%alist-fx trim-stats 'trims-executed 0)))
    (u8-put-u32-le! buf 44 (fxmax 0 (%alist-fx trim-stats 'async-trims 0)))
    (u8-put-u32-le! buf 48 (fxmax 0 (%alist-fx trim-stats 'sync-trims 0)))
    (u8-put-u32-le! buf 52 (fxmax 0 (%alist-fx trim-stats 'urgent-trims 0)))
    (u8-put-u32-le! buf 56 (fxmax 0 (%alist-fx trim-stats 'spans-evicted 0)))
    (u8-put-u32-le! buf 60 (fxmax 0 (%alist-fx trim-stats 'bytes-advised-mib 0)))
    buf))

;; Run bidirectional template-whitespace aligned `1`-TG `Tier-1` verification on `rt`.
(def (%run-live-aligned-probe! rt (prompt-utf8 : :string) (lemma-utf8 : :string)
                               (eps-hw : :fixnum) (max-toks : :fixnum) (max-pfx : :fixnum))
  (let* ((g          (model-session-graph rt))
         (tenc       (vector-ref rt 14))
         (turns-wire (string-append (string (integer->char 1)) "user" (string (integer->char 2)) prompt-utf8))
         (pids       (model-session-encode-chat-tokens rt turns-wire #f))
         (lids       (model-session-encode-text rt lemma-utf8))
         (np         (length pids)))
    (if (or (null? lids) (fx< np 2))
      (values (qsm.make-cross-vocab-seq-verify-result 'reject-drop 0 0 0 0 #f 0) 0)
      (let* ((n-pf         (fx- np 1))
             (pf           (let lp ((xs pids) (i 0) (acc '()))
                             (if (fx>= i n-pf) (reverse acc) (lp (cdr xs) (fx+ i 1) (cons (car xs) acc)))))
             (ou8          (make-u8vector 256 0))
             (st4          (make-u32vector 4 0))
             (prev-tok     (:- (list-ref pids n-pf) :fixnum))
             (have-logits? #f)
             (last-top1    -1)
             (run-step!
               (lambda ()
                 (vector-set! rt 7 prev-tok)
                 (vector-set! rt 8 #t)
                 (vector-set! rt 9 #f)
                 (let ((rc (model-session-next-piece! rt 0.0 42 ou8 st4)))
                   (if (fx< (:- rc :fixnum) 0)
                     #f
                     (begin
                       (set! last-top1 (:- (vector-ref rt 7) :fixnum))
                       (set! have-logits? #t)
                       #t))))))
        (model-session-reset! rt)
        (model-session-prefill-delta! rt pf n-pf)
        (qsm.gpu-prog-verify-cross-vocab-sequence-aligned!
          lids
          (lambda (_pfx-idx)
            (if (and (not have-logits?) (not (run-step!)))
              (values #f -1 "" 0)
              (let* ((last-nb (graph-tape-encoder-last-lm-nb tenc))
                     (pr      (qsm.gpu-prog-targeted-token-margin! g last-top1 last-lm-nb: last-nb))
                     (txt     (model-session-decode-tokens->string rt (list last-top1))))
                (values (qsm.targeted-margin-probe-result-ok? pr)
                        last-top1 txt
                        (qsm.targeted-margin-probe-result-margin-milli pr)))))
          (lambda (_pfx-idx top1-tok)
            (set! prev-tok (:- top1-tok :fixnum))
            (set! have-logits? #f)
            #t)
          (lambda (_idx target-tok)
            (if (and (not have-logits?) (not (run-step!)))
              (values #f 0 0)
              (let* ((last-nb (graph-tape-encoder-last-lm-nb tenc))
                     (pr      (qsm.gpu-prog-targeted-token-margin! g target-tok last-lm-nb: last-nb)))
                (set! have-logits? #f)
                (set! prev-tok (:- target-tok :fixnum))
                (values (qsm.targeted-margin-probe-result-ok? pr)
                        (qsm.targeted-margin-probe-result-margin-milli pr)
                        (qsm.targeted-margin-probe-result-tgs-dispatched pr)))))
          eps-hw-milli: eps-hw
          max-tokens-cap: (fxmax 1 (fxmin qsm.+kgs4-cross-vocab-max-tokens+ max-toks))
          max-prefix-cap: (fxmax 0 (fxmin qsm.+kgs4-template-ws-max-prefix+ max-pfx)))))))

;; Opcode 29 (`+op-idwr-full-tier1-probe+`): `WTC-1` fail-closed worker `Tier-1` handler.
(def (full-rt-worker-handle-tier1-probe!
       _host (st : full-rt-worker-ctx) conn req (seq : :fixnum)
       active-turns-box kv-gen-box shutting-down?-fn) => :void
  (let* ((plen    (u8-ref-u32-le req 20))
         (llen    (u8-ref-u32-le req 24))
         (eps-hw  (fxmax 0 (u8-ref-u32-le req 28)))
         (max-tk  (fxmax 1 (u8-ref-u32-le req 32)))
         (max-px  (u8-ref-u32-le req 36))
         (tot-len (fx+ plen llen))
         (pay     (if (and (fx> plen 0) (fx> llen 0)
                           (fx<= plen qsm.+wtc-max-prompt-bytes+)
                           (fx<= llen qsm.+wtc-max-lemma-bytes+))
                    (%read-exact conn tot-len)
                    #f))
         (send!   (lambda (buf)
                    (host-port-write-subu8vector! buf 0 +full-rpc-frame-bytes+ conn)
                    (force-output conn)))
         (admit-now
           (lambda ()
             (let ((rt (full-rt-worker-ctx-rt st)))
               (qsm.worker-tier1-probe-admission
                 (and (shutting-down?-fn) #t)
                 (and rt #t)
                 (and rt (model-session-graph rt) #t)
                 (:- (atomic-fxbox-ref active-turns-box (memory-order acquire)) :fixnum)
                 (:- (host-hw-vm-pressure-level) :fixnum)
                 plen llen qsm.+wtc-max-prompt-bytes+ qsm.+wtc-max-lemma-bytes+)))))
    (if (or (not pay) (not (fx= (admit-now) 1)))
      (begin
        (let ((ep (host-console-error-port)))
          (display (string-append "[worker-tier1-probe] status=skipped loaded="
                                  (if (full-rt-worker-ctx-rt st) "1" "0")
                                  " active_turns="
                                  (number->string (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                                  " vm_pressure="
                                  (number->string (host-hw-vm-pressure-level))
                                  " plen=" (number->string plen)
                                  " llen=" (number->string llen) "\n")
                   ep)
          (force-output ep))
        (send! (%pack-probe-reply seq 3 0 #f 0 0 0 0 0 0 0 (full-rt-worker-cold-trim-stats))))
      (with-catch
        (lambda (e)
          (display "[worker-tier1-probe] fault: " (host-console-error-port))
          (display-exception e (host-console-error-port))
          (send! (%pack-probe-reply seq 2 0 #f 0 0 0 0 0 0 0 (full-rt-worker-cold-trim-stats))))
        (lambda ()
          (let ((prompt-utf8 (utf8-decode-slice pay 0 plen))
                (lemma-utf8  (utf8-decode-slice pay plen tot-len)))
            (let ((reply
                    (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                      (if (not (fx= (admit-now) 1))
                        (%pack-probe-reply seq 3 0 #f 0 0 0 0 0 0 0 (full-rt-worker-cold-trim-stats))
                        (let* ((rt   (full-rt-worker-ctx-rt st))
                               (prog (model-session-graph rt))
                               (c4   (full-rt-worker-ctx-c4-stack st))
                               (pdrv (pre-wired-expert-slab-driver-for-prog prog))
                               (reset-c4!
                                 (lambda ()
                                   (when (c4-rewriter-stack? c4)
                                     (c4-rewriter-stack-on-turn-reset! c4)
                                     (let ((cs32 (c4-rewriter-stack-active-certified-super32 c4)))
                                       (when (certified-super32-bank? cs32)
                                         (certified-super32-bank-acknowledge-prefix-rewind! cs32 0)))))))
                          ;; Ensure exact 0-ULP certificate and clean C4/Super32 state for Tier-1 margin probe.
                          (when pdrv (pre-wired-expert-slab-driver-set-certificate! pdrv ZeroUlpExactCert.))
                          (reset-c4!)
                          (let-values (((res pfx-al)
                                        (%run-live-aligned-probe! rt prompt-utf8 lemma-utf8 eps-hw max-tk max-px)))
                            ;; `WTC-1f`: Cleanly reset live KV (`live_kv_len == gpu_prog_pos == 0`)
                            ;; and advance `kv_gen` so probe tokens NEVER bleed into user turns.
                            (model-session-reset! rt)
                            (reset-c4!)
                            (full-rt-wave-session-rollback-dflash! prog 0)
                            (full-rt-worker-ctx-live-kv-rev-set! st '())
                            (full-rt-worker-ctx-live-kv-len-set! st 0)
                            (full-rt-worker-ctx-last-clean-pf-len-set! st 0)
                            (atomic-fxbox-fetch-add! kv-gen-box 1 (memory-order acquire-release))
                            (let* ((trep  (full-rt-worker-trigger-quiescent-cold-trim! prog 1))
                                   (tact  (if (qsm.cold-expert-trim-report? trep)
                                            (qsm.cold-expert-trim-report-action-code trep)
                                            0))
                                   (tstat (full-rt-worker-cold-trim-stats))
                                   (ep    (host-console-error-port)))
                              (display (string-append "[worker-tier1-probe] status=executed lemma=" lemma-utf8
                                                      " verdict=" (symbol->string (qsm.cross-vocab-seq-verify-result-verdict-sym res))
                                                      " min_m=" (number->string (qsm.cross-vocab-seq-verify-result-min-margin-milli res))
                                                      " chk=" (number->string (qsm.cross-vocab-seq-verify-result-tokens-checked res))
                                                      "/" (number->string (qsm.cross-vocab-seq-verify-result-tokens-total res))
                                                      " pfx=" (number->string pfx-al)
                                                      " trim_act=" (number->string tact)
                                                      " trims=" (number->string (%alist-fx tstat 'trims-executed 0)) "\n")
                                       ep)
                              (force-output ep)
                              (%pack-probe-reply
                                seq 1
                                (%verdict-sym->code (qsm.cross-vocab-seq-verify-result-verdict-sym res))
                                (qsm.cross-vocab-seq-verify-result-short-circuited? res)
                                pfx-al
                                (qsm.cross-vocab-seq-verify-result-min-margin-milli res)
                                (qsm.cross-vocab-seq-verify-result-tokens-total res)
                                (qsm.cross-vocab-seq-verify-result-tokens-checked res)
                                (qsm.cross-vocab-seq-verify-result-waves-saved res)
                                (qsm.cross-vocab-seq-verify-result-total-tgs-dispatched res)
                                tact tstat))))))))
              (send! reply)))))))
  (void))
