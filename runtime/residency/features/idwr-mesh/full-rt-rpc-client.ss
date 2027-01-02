;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Coordinator-Side TCP Client for Full-Model Metal 3 Coherent Chat RPC
;;; (`runtime/residency/features/idwr-mesh/full-rt-rpc-client.ss`).
;;;
;;; Strictly 0-MB-GPU Coordinator-Safe:
;;;   - ZERO GPU/Metal, ZERO `models/`, ZERO `runtime/decode/` imports!
;;;   - Speaks the exact 64-byte little-endian binary TCP protocol of
;;;     `full-rt-rpc.ss` (opcodes 25..28) so the Coordinator boots without
;;;     importing the Worker's GPU execution stack.

(import :std/sync/atomic
        :std/encoding/json
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +full-rpc-magic+
  +full-rpc-frame-bytes+
  +op-idwr-full-prefill+
  +op-idwr-full-step+
  +op-idwr-full-stream+
  +op-idwr-full-warm+
  +op-idwr-full-tier1-probe+
  +stream-status-token+
  +stream-status-done+
  +stream-status-reasoning+
  +stream-flag-exact-lossless+
  full-rt-encode-stream-flags
  full-rt-stream-flags-exact-lossless?
  full-rt-rpc-client-io-fault-count
  reset-full-rt-rpc-client-io-fault-count!
  remote-moe-full-prefill!
  remote-moe-full-step!
  remote-moe-full-warm!
  remote-moe-full-tier1-probe!
  remote-moe-full-stream!
  open-remote-moe-full-stream!
  remote-moe-full-stream-next!
  remote-moe-full-stream-close!)

(def +full-rpc-magic+       #x4B4D4F45)
(def +full-rpc-frame-bytes+ 64)
(def +op-idwr-full-prefill+ 25)
(def +op-idwr-full-step+    26)
(def +op-idwr-full-stream+      27)
(def +op-idwr-full-warm+        28)
(def +op-idwr-full-tier1-probe+ 29)
(def +stream-status-token+       10)
(def +stream-status-done+        11)
(def +stream-status-reasoning+   12)
(def +stream-flag-exact-lossless+ 1)

(def (full-rt-encode-stream-flags (exact-lossless? : :boolean)) => :fixnum
  (if exact-lossless? +stream-flag-exact-lossless+ 0))

(def (full-rt-stream-flags-exact-lossless? (flags : :fixnum)) => :boolean
  (not (fx= (fxand flags +stream-flag-exact-lossless+) 0)))

(def %full-rt-rpc-client-faults (make-atomic-fxbox 0))
(def %client-telem-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (full-rt-rpc-client-io-fault-count) => :fixnum
  (atomic-fxbox-ref %full-rt-rpc-client-faults (memory-order acquire)))

(def (reset-full-rt-rpc-client-io-fault-count!) => :void
  (atomic-fxbox-set! %full-rt-rpc-client-faults 0 (memory-order release))
  (void))

(def (%client-rpc-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %full-rt-rpc-client-faults 1 (memory-order acquire-release))
      (display (string-append "[full-rt-rpc-client] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(def (%decode-accel-json raw-u8)
  (if (or (not (u8vector? raw-u8)) (fx<= (u8vector-length raw-u8) 0))
    #f
    (with-catch
      (lambda (_e)
        (atomic-fxbox-fetch-add! %full-rt-rpc-client-faults 1 (memory-order relaxed))
        #f)
      (lambda ()
        (let ((obj (string->json (utf8->string raw-u8) %client-telem-read-opts)))
          (if (hash-table? obj) obj #f))))))

(def (%put-u32! buf idx val)
  (u8-put-u32-le! buf (* idx 4) (inexact->exact (max 0 val))))

(def (%get-u32 buf idx)
  (u8-ref-u32-le buf (* idx 4)))

(def (%enc-frame op seq status words)
  (let ((buf (make-u8vector +full-rpc-frame-bytes+ 0)))
    (%put-u32! buf 0 +full-rpc-magic+)
    (%put-u32! buf 1 op)
    (%put-u32! buf 2 seq)
    (%put-u32! buf 3 status)
    (let lp ((xs words) (i 4))
      (when (and (pair? xs) (< i 16))
        (%put-u32! buf i (car xs))
        (lp (cdr xs) (+ i 1))))
    buf))

(def (%write-exact-bytes port buf start end)
  (let lp ((off start))
    (when (< off end)
      (let ((k (host-port-write-subu8vector! buf off end port)))
        (when (and (number? k) (> k 0))
          (lp (+ off k)))))))

(def (%write-frame+payload! conn hdr payload plen)
  (if (or (not payload) (<= plen 0))
    (%write-exact-bytes conn hdr 0 64)
    (let ((pkt (make-u8vector (+ 64 plen) 0)))
      (subu8vector-move! hdr 0 64 pkt 0)
      (subu8vector-move! payload 0 plen pkt 64)
      (%write-exact-bytes conn pkt 0 (+ 64 plen)))))

(def (%read-exact-bytes port n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (= got n)
        buf
        (let ((k (host-port-read-subu8vector! buf got n port)))
          (if (or (not (number? k)) (<= k 0)) #f (lp (+ got k))))))))

(def (%client-next-seq! client) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (.@ client seq-box) 1 (memory-order relaxed)) 1))

(def (remote-moe-full-prefill! client slot turns-str)
  (let* ((seq (%client-next-seq! client))
         (pbytes (string->utf8 turns-str))
         (plen (u8vector-length pbytes))
         (hdr (%enc-frame +op-idwr-full-prefill+ seq 0 (list slot plen)))
         (conn (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                                     port-number: (.@ client tcp-port)
                                                     coalesce: #f))))
    (try
      (%write-frame+payload! conn hdr pbytes plen)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+)
                     (= (%get-u32 rep 1) +op-idwr-full-prefill+)
                     (= (%get-u32 rep 2) seq) (= (%get-u32 rep 3) 1))
          (error "remote-moe-full-prefill!: worker prefill failed" slot))
        `((active-slot   . ,(%get-u32 rep 4))
          (vocab-size    . ,(%get-u32 rep 5))
          (prompt-tokens . ,(%get-u32 rep 6))
          (prefill-ms    . ,(/ (%get-u32 rep 7) 1000.0))
          (rss-mb        . ,(%get-u32 rep 8))))
      (finally (%client-rpc-step! "prefill-client-close" (lambda () (host-port-close! conn)))))))

(def (remote-moe-full-step! client (temperature 0.0) (seed 42))
  (let* ((seq (%client-next-seq! client))
         (tm (inexact->exact (round (* (max 0.0 temperature) 1000.0))))
         (hdr (%enc-frame +op-idwr-full-step+ seq 0 (list tm (max 1 seed))))
         (conn (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                                     port-number: (.@ client tcp-port)
                                                     coalesce: #f))))
    (try
      (host-port-write-subu8vector! hdr 0 64 conn)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+)
                     (= (%get-u32 rep 1) +op-idwr-full-step+)
                     (= (%get-u32 rep 2) seq) (= (%get-u32 rep 3) 1))
          (error "remote-moe-full-step!: worker step failed"))
        (let* ((plen (%get-u32 rep 8))
               (pbuf (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
               (piece (if pbuf (utf8->string pbuf) "")))
          `((tok-id  . ,(%get-u32 rep 4))
            (is-eos  . ,(= 1 (%get-u32 rep 5)))
            (nan-inf . ,(%get-u32 rep 6))
            (step-ms . ,(/ (%get-u32 rep 7) 1000.0))
            (rss-mb  . ,(%get-u32 rep 9))
            (piece   . ,piece))))
      (finally (%client-rpc-step! "step-client-close" (lambda () (host-port-close! conn)))))))

(def (open-remote-moe-full-stream! client slot turns-str max-tokens
                                   (temperature 0.0) (seed 42)
                                   (strategy-name "tree-spec")
                                   (enable-thinking? 'inherit)
                                   (reasoning-effort 0)
                                   (exact-lossless? #f))
  (let* ((seq (%client-next-seq! client))
         (tbytes (string->utf8 turns-str))
         (tlen   (u8vector-length tbytes))
         (sbytes (string->utf8 (if (string? strategy-name) strategy-name "tree-spec")))
         (slen   (u8vector-length sbytes))
         (tm     (inexact->exact (round (* (max 0.0 temperature) 1000.0))))
         (th-w   (cond ((eq? enable-thinking? #t) 1) ((eq? enable-thinking? #f) 2) (else 0)))
         ;; Preserve TG-4 disjoint effort wire (`0..3` symbolic, `16..16384` explicit `thinking_budget`).
         (ef-w   (if (fixnum? reasoning-effort) (fxmax 0 (fxmin 16384 reasoning-effort)) 0))
         (sflags (full-rt-encode-stream-flags (and exact-lossless? #t)))
         (hdr    (%enc-frame +op-idwr-full-stream+ seq 0
                   (list slot tlen (max 1 max-tokens) tm (max 1 seed) slen th-w ef-w sflags)))
         (conn   (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                                       port-number: (.@ client tcp-port)
                                                       coalesce: #f))))
    (let ((pkt (make-u8vector (+ 64 tlen slen) 0)))
      (subu8vector-move! hdr 0 64 pkt 0)
      (when (> tlen 0) (subu8vector-move! tbytes 0 tlen pkt 64))
      (when (> slen 0) (subu8vector-move! sbytes 0 slen pkt (+ 64 tlen)))
      (%write-exact-bytes conn pkt 0 (+ 64 tlen slen))
      (force-output conn))
    (let ((ack (%read-exact-bytes conn 64)))
      (unless (and ack (= (%get-u32 ack 0) +full-rpc-magic+)
                   (= (%get-u32 ack 1) +op-idwr-full-stream+)
                   (= (%get-u32 ack 2) seq) (= (%get-u32 ack 3) 1))
        (let* ((hdr-ok? (and ack (= (%get-u32 ack 0) +full-rpc-magic+)
                             (= (%get-u32 ack 1) +op-idwr-full-stream+)
                             (= (%get-u32 ack 2) seq)))
               (ecod (if hdr-ok? (%get-u32 ack 4) 0))
               (elen (if hdr-ok? (min 1024 (%get-u32 ack 5)) 0))
               (ebuf (if (and (or (= ecod 2) (= ecod 4) (= ecod 5)) (> elen 0)) (%read-exact-bytes conn elen) #f))
               (edet (if ebuf (utf8->string ebuf) "")))
          (%client-rpc-step! "stream-open-fail-close" (lambda () (host-port-close! conn)))
          (cond
            ((= ecod 1)
             (error "open-remote-moe-full-stream!: host UMA WindowServer guard rejected admission (insufficient free zero-swap RAM; close heavy apps or switch to openjev-4b)" slot))
            ((= ecod 2)
             (error (if (> (string-length edet) 0)
                      (string-append "open-remote-moe-full-stream!: residency circuit breaker denied GPU wave (" edet ")")
                      "open-remote-moe-full-stream!: residency circuit breaker denied GPU wave (host memory pressure elevated)")
                    slot))
            ((= ecod 3)
             (error "open-remote-moe-full-stream!: worker prefill wave returned non-positive token count" slot))
            ((= ecod 4)
             (error (if (> (string-length edet) 0)
                      (string-append "open-remote-moe-full-stream!: worker exception during stream prefill: " edet)
                      "open-remote-moe-full-stream!: worker raised exception during stream prefill (see worker stderr)")
                    slot))
            ((= ecod 5)
             (error (if (> (string-length edet) 0)
                      (string-append "open-remote-moe-full-stream!: prefill deadline exceeded (" edet ")")
                      "open-remote-moe-full-stream!: prefill deadline exceeded (abnormal prefill stall)")
                    slot))
            (else
             (error "open-remote-moe-full-stream!: worker prefill/stream open failed"
                    slot
                    (if ack
                      (list 'hdr (%get-u32 ack 0) (%get-u32 ack 1) (%get-u32 ack 3) (%get-u32 ack 4) tlen)
                      (list 'tcp-eof tlen)))))))
      (vector conn seq (%get-u32 ack 5) (%get-u32 ack 6) 0 (%get-u32 ack 8) #f
              (fxmin (%get-u32 ack 6) (%get-u32 ack 9))))))

(def (remote-moe-full-stream-close! h)
  (when (and (vector? h) (not (vector-ref h 6)))
    (vector-set! h 6 #t)
    (%client-rpc-step! "stream-client-close" (lambda () (host-port-close! (vector-ref h 0))))))

(def (remote-moe-full-stream-next! h)
  (let* ((conn     (vector-ref h 0))
         (vs       (vector-ref h 2))
         (nprompt  (vector-ref h 3))
         (emitted  (vector-ref h 4))
         (last-rss (vector-ref h 5))
         (ncached  (if (fx>= (vector-length h) 8) (fxmin nprompt (fxmax 0 (vector-ref h 7))) 0))
         (frm      (%read-exact-bytes conn 64)))
    (cond
     ((not frm)
      ;; Theorem 132: Fail-closed on unexpected worker TCP EOF before DONE frame;
      ;; never fabricate a silent `done` receipt with `waves=0`!
      (remote-moe-full-stream-close! h)
      (error "remote-moe-full-stream-next!: unexpected worker TCP EOF before DONE frame"
             emitted nprompt))
     ((not (= (%get-u32 frm 0) +full-rpc-magic+))
      (let ((bad-magic (%get-u32 frm 0)))
        (remote-moe-full-stream-close! h)
        (error "remote-moe-full-stream-next!: invalid worker stream frame magic"
               bad-magic emitted)))
     (else
      (let ((st (%get-u32 frm 3)))
        (cond
         ((or (= st +stream-status-token+) (= st +stream-status-reasoning+))
          (let* ((tid   (%get-u32 frm 4))
                 (step  (%get-u32 frm 5))
                 (plen  (%get-u32 frm 6))
                 (rss   (%get-u32 frm 7))
                 (pbuf  (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
                 (piece (if pbuf (utf8-decode-slice pbuf 0 (u8vector-length pbuf)) "")))
            (vector-set! h 4 (+ emitted 1))
            (vector-set! h 5 rss)
            (list (if (= st +stream-status-reasoning+) 'reasoning 'token) step tid piece)))
         ((= st +stream-status-done+)
          (let* ((mlen  (%get-u32 frm 13))
                 (mbuf  (if (and (fx> mlen 0) (fx<= mlen 8192)) (%read-exact-bytes conn mlen) #f))
                 (accel (and mbuf (%decode-accel-json mbuf))))
            (remote-moe-full-stream-close! h)
            (cons 'done
                  `((vocab-size            . ,vs)
                    (prompt-tokens-encoded . ,nprompt)
                    (cached-prompt-tokens  . ,ncached)
                    (tokens-generated      . ,(%get-u32 frm 4))
                    (waves                 . ,(%get-u32 frm 5))
                    (draft-proposed        . ,(%get-u32 frm 6))
                    (draft-accepted        . ,(%get-u32 frm 7))
                    (avg-tau               . ,(/ (%get-u32 frm 8) 100.0))
                    (elapsed-ms            . ,(%get-u32 frm 9))
                    (end-rss-mb            . ,(%get-u32 frm 10))
                    (total-nan-inf         . ,(%get-u32 frm 11))
                    (finish-reason         . ,(if (= (%get-u32 frm 12) 1) 'length 'stop))
                    (acceleration          . ,accel)))))
         (else
          (let* ((ecod (%get-u32 frm 4))
                 (elen (%get-u32 frm 5))
                 (ebuf (and (fx> elen 0) (fx<= elen 1024) (%read-exact-bytes conn elen)))
                 (emsg (and ebuf (utf8-decode-slice ebuf 0 (u8vector-length ebuf)))))
            (remote-moe-full-stream-close! h)
            (if (and (string? emsg) (fx> (string-length emsg) 0))
              (error (string-append "remote-moe-full-stream-next!: worker stream error (status="
                                    (number->string st) ", code=" (number->string ecod) "): " emsg)
                     st ecod)
              (error "remote-moe-full-stream-next!: worker stream error status" st ecod))))))))))

(def (remote-moe-full-warm! client slot async?: (async? #f))
  (let* ((seq  (%client-next-seq! client))
         (req  (%enc-frame +op-idwr-full-warm+ seq 0 (list slot (if async? 1 0))))
         (conn (host-transport-open-tcp-client
                 (list server-address: (.@ client host-addr)
                       port-number:    (.@ client tcp-port)
                       coalesce:       #f))))
    (try
      (host-port-write-subu8vector! req 0 64 conn)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+) (= (%get-u32 rep 3) 1))
          (let* ((elen (if (and rep (= (%get-u32 rep 0) +full-rpc-magic+)) (%get-u32 rep 5) 0))
                 (ebuf (and (> elen 0) (<= elen 4096) (%read-exact-bytes conn elen)))
                 (edet (and ebuf (utf8->string ebuf))))
            (error (if (and (string? edet) (> (string-length edet) 0))
                     (string-append "remote-moe-full-warm!: " edet)
                     "remote-moe-full-warm!: worker error")
                   slot)))
        (let ((phase (%get-u32 rep 8)))
          `((active-slot . ,(%get-u32 rep 4))
            (vocab-size  . ,(%get-u32 rep 5))
            (warm-ms     . ,(/ (%get-u32 rep 6) 1000.0))
            (rss-mb      . ,(%get-u32 rep 7))
            (warm-phase  . ,phase)
            (async?      . ,(and async? #t)))))
      (finally (%client-rpc-step! "warm-client-close" (lambda () (host-port-close! conn)))))))

(def (remote-moe-full-stream! client slot turns-str max-tokens
                              (temperature 0.0) (seed 42)
                              (strategy-name "tree-spec")
                              (on-piece-fn #f)
                              (enable-thinking? 'inherit))
  (let ((h (open-remote-moe-full-stream! client slot turns-str max-tokens temperature seed strategy-name enable-thinking?)))
    (let lp ()
      (let ((ev (remote-moe-full-stream-next! h)))
        (if (eq? (car ev) 'token)
          (begin
            (when on-piece-fn (on-piece-fn (cadr ev) (caddr ev) (cadddr ev)))
            (lp))
          (cdr ev))))))

;; Opcode 29 (`+op-idwr-full-tier1-probe+`): Zero-GPU coordinator RPC dispatching
;; a `WTC-1` idle-gated `1`-TG cross-vocab margin probe to the isolated GPU worker.
;; Returns a pure Scheme alist (status `'executed | 'skipped | 'error`, verdict,
;; signed `min-margin-milli`, `tokens-checked`, `waves-saved`, `tgs-dispatched`,
;; `prefix-aligned`, and live worker `cold-expert-trim` stats).
(def (remote-moe-full-tier1-probe! client (slot 0) (prompt-utf8 "") (lemma-utf8 "")
                                   eps-hw-milli:   (eps-hw 15)
                                   max-tokens-cap: (max-toks 32)
                                   max-prefix-cap: (max-pfx 2))
  (let* ((seq    (%client-next-seq! client))
         (pbytes (string->utf8 (if (string? prompt-utf8) prompt-utf8 "")))
         (lbytes (string->utf8 (if (string? lemma-utf8) lemma-utf8 "")))
         (plen   (u8vector-length pbytes))
         (llen   (u8vector-length lbytes))
         (hdr    (%enc-frame +op-idwr-full-tier1-probe+ seq 0
                             (list (max 0 slot) plen llen (max 0 eps-hw) (max 1 max-toks) (max 0 max-pfx))))
         (conn   (host-transport-open-tcp-client
                   (list server-address: (.@ client host-addr)
                         port-number:    (.@ client tcp-port)
                         coalesce:       #f))))
    (try
      (let ((pkt (make-u8vector (+ 64 plen llen) 0)))
        (subu8vector-move! hdr 0 64 pkt 0)
        (when (> plen 0) (subu8vector-move! pbytes 0 plen pkt 64))
        (when (> llen 0) (subu8vector-move! lbytes 0 llen pkt (+ 64 plen)))
        (%write-exact-bytes conn pkt 0 (+ 64 plen llen))
        (force-output conn))
      (let ((rep (%read-exact-bytes conn 64)))
        (if (not (and rep (= (%get-u32 rep 0) +full-rpc-magic+)
                      (= (%get-u32 rep 1) +op-idwr-full-tier1-probe+)
                      (= (%get-u32 rep 2) seq)))
          `((status . error) (verdict-sym . reject-drop) (min-margin-milli . 0))
          (let* ((st-code (%get-u32 rep 3))
                 (w4      (%get-u32 rep 4))
                 (vcode   (bitwise-and w4 #xF))
                 (sc?     (= 1 (bitwise-and (arithmetic-shift w4 -4) 1)))
                 (pfx-al  (bitwise-and (arithmetic-shift w4 -5) #x7))
                 (tr-act  (bitwise-and (arithmetic-shift w4 -8) #x7))
                 (is-moe? (= 1 (bitwise-and (arithmetic-shift w4 -11) 1)))
                 (str-k   (max 1 (bitwise-and (arithmetic-shift w4 -12) #xF)))
                 (n-spans (arithmetic-shift w4 -16))
                 (bmargin (min 2000000 (%get-u32 rep 5)))
                 (margin  (- bmargin 1000000))
                 (vsym    (cond ((= vcode 1) 'mount-zero-gpu)
                                ((= vcode 2) 'tie-reanchor-one-wave)
                                ((= vcode 3) 'slash-byzantine)
                                (else        'reject-drop)))
                 (trims   (%get-u32 rep 10))
                 (atrims  (%get-u32 rep 11))
                 (strims  (%get-u32 rep 12))
                 (utrims  (%get-u32 rep 13))
                 (sp-ev   (%get-u32 rep 14))
                 (b-mib   (%get-u32 rep 15)))
            `((status               . ,(cond ((= st-code 1) 'executed)
                                             ((= st-code 3) 'skipped)
                                             (else          'error)))
              (verdict-sym          . ,vsym)
              (min-margin-milli     . ,margin)
              (tokens-total         . ,(%get-u32 rep 6))
              (tokens-checked       . ,(%get-u32 rep 7))
              (waves-saved          . ,(%get-u32 rep 8))
              (total-tgs-dispatched . ,(%get-u32 rep 9))
              (short-circuited?     . ,sc?)
              (prefix-aligned       . ,pfx-al)
              (cold-expert-trim     . ((is-moe            . ,is-moe?)
                                       (expert-span-count . ,n-spans)
                                       (stride-k          . ,str-k)
                                       (has-async-actor   . #t)
                                       (action-code       . ,tr-act)
                                       (trims-executed    . ,trims)
                                       (async-trims       . ,atrims)
                                       (sync-trims        . ,strims)
                                       (urgent-trims      . ,utrims)
                                       (spans-evicted     . ,sp-ev)
                                       (bytes-advised-mib . ,b-mib)))))))
      (finally (%client-rpc-step! "tier1-probe-client-close" (lambda () (host-port-close! conn)))))))
