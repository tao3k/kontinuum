;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 64B Binary Wire Codec, Shared RPC Atomics, ECC KV Alignment, and
;;; Non-Streaming Opcodes (`25` prefill, `26` step, `28` warm) (`full-rt-rpc-wire.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .@)
        "full-rt-feature-assembly.ss"
        "full-rt-slot-orchestrator.ss"
        "worker-tier1-trim-actor.ss"
        "wave-session-runner.ss"
        "full-rt-rpc-client.ss"
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-footprint-kb)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-graph model-session-vocab-size
                 model-session-next-input-tok model-session-next-piece!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-has-recurrent?
                 gpu-prog-op-count gpu-prog-read-op +mg-op-gqa-attn+)
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-mu
                 full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/engine resolve-decode-strategy)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
                 residency-wave-guard-snapshot-budget residency-wave-budget-admit-gpu-wave?
                 residency-wave-guard-execute!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-displayln host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  %put-u32! %get-u32 %enc-frame-4words-into! %enc-frame
  %write-frame+payload! %read-exact-bytes
  %full-rt-rpc-io-faults %full-rt-active-turns %full-rt-kv-gen %full-rt-silence-warm
  +egress-inline-write-cap+ egress-use-inline-write?
  full-rt-rpc-io-fault-count reset-full-rt-rpc-io-fault-count!
  %full-rt-sync-ecc-live-kv-locked! %full-rt-rpc-step!
  full-rt-worker-handle-warm!
  full-rt-worker-handle-prefill!
  full-rt-worker-handle-step!)

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

(def (%put-u32! buf idx val)
  (u8-put-u32-le! buf (* idx 4) (inexact->exact (max 0 val))))

(def (%get-u32 buf idx)
  (u8-ref-u32-le buf (* idx 4)))

;; Zero-allocation 64-byte frame header writer directly into `wave-buf[wo..wo+64)`.
(def (%enc-frame-4words-into! buf (wo : :fixnum) (op : :fixnum) (seq : :fixnum) (status : :fixnum)
                              (w0 : :fixnum) (w1 : :fixnum) (w2 : :fixnum) (w3 : :fixnum)) => :void
  (u8-put-u32-le! buf wo +full-rpc-magic+)
  (u8-put-u32-le! buf (fx+ wo 4) op)
  (u8-put-u32-le! buf (fx+ wo 8) seq)
  (u8-put-u32-le! buf (fx+ wo 12) status)
  (u8-put-u32-le! buf (fx+ wo 16) (fxmax 0 w0))
  (u8-put-u32-le! buf (fx+ wo 20) (fxmax 0 w1))
  (u8-put-u32-le! buf (fx+ wo 24) (fxmax 0 w2))
  (u8-put-u32-le! buf (fx+ wo 28) (fxmax 0 w3))
  (do ((k 32 (fx+ k 4))) ((fx>= k 64)) (u8-put-u32-le! buf (fx+ wo k) 0))
  (void))

(def (%enc-frame op seq status words)
  (def b (make-u8vector 64 0))
  (%put-u32! b 0 +full-rpc-magic+)
  (%put-u32! b 1 op)
  (%put-u32! b 2 seq)
  (%put-u32! b 3 status)
  (let lp ((ws words) (i 4))
    (when (and (pair? ws) (< i 16))
      (%put-u32! b i (car ws))
      (lp (cdr ws) (fx1+ i))))
  b)

(def (%write-frame+payload! conn hdr payload plen)
  (if (<= plen 0)
    (host-port-write-subu8vector! hdr 0 64 conn)
    (let (pkt (make-u8vector (+ 64 plen) 0))
      (subu8vector-move! hdr 0 64 pkt 0)
      (subu8vector-move! payload 0 plen pkt 64)
      (host-port-write-subu8vector! pkt 0 (+ 64 plen) conn))))

(def (%read-exact-bytes port n)
  (def buf (make-u8vector n 0))
  (let lp ((got 0))
    (if (= got n) buf
      (let (k (host-port-read-subu8vector! buf got n port))
        (if (or (not (number? k)) (<= k 0)) #f (lp (+ got k)))))))

(def %full-rt-rpc-io-faults (make-atomic-fxbox 0))
(def %full-rt-active-turns  (make-atomic-fxbox 0))
(def %full-rt-kv-gen        (make-atomic-fxbox 0))
(def %full-rt-silence-warm  (%feat silence-warm make-controller))

(def +egress-inline-write-cap+ 4096)

(def (egress-use-inline-write? (wlen : :fixnum) (procs : :fixnum)
                               (inline-cap : :fixnum := +egress-inline-write-cap+)) => :boolean
  (or (fx<= procs 1) (fx<= wlen inline-cap)))

(def (full-rt-rpc-io-fault-count) => :fixnum
  (atomic-fxbox-ref %full-rt-rpc-io-faults (memory-order acquire)))

(def (reset-full-rt-rpc-io-fault-count!) => :void
  (atomic-fxbox-set! %full-rt-rpc-io-faults 0 (memory-order release)) (void))

(def (%full-rt-ecc-swa-ring-slack prog) => :fixnum
  (def nops (gpu-prog-op-count prog))
  (def op   (make-u32vector 40 0))
  (def min-s #x3FFFFFFF)
  (do ((i 0 (fx1+ i))) ((fx>= i nops))
    (gpu-prog-read-op prog i op)
    (when (fx= (u32vector-ref op 0) +mg-op-gqa-attn+)
      (let ((kv-cap (u32vector-ref op 28)) (swa-win (u32vector-ref op 30)))
        (when (and (fx> kv-cap 0) (fx> swa-win 0))
          (set! min-s (fxmin min-s (fxmax 1 (fx- kv-cap swa-win))))))))
  (if (fx= min-s #x3FFFFFFF) 0 min-s))

(def (%full-rt-sync-ecc-live-kv-locked!
       (st : full-rt-worker-ctx) prog (pos-before : :fixnum)) => :void
  (def pos-after (:- (gpu-prog-pos prog) :fixnum))
  (def delta     (fx- pos-after pos-before))
  (def swa-slack (%full-rt-ecc-swa-ring-slack prog))
  (def live-ok?  (and (not (gpu-prog-has-recurrent? prog))
                      (fx> pos-before 0)
                      (fx= pos-before (full-rt-worker-ctx-live-kv-len st))
                      (fx>= delta 0)
                      (or (fx<= swa-slack 0) (fx< (fx+ delta 16) swa-slack))))
  (if live-ok?
    (when (fx> delta 0)
      (gpu-prog-set-pos! prog pos-before)
      (full-rt-wave-session-rollback-dflash! prog pos-before))
    (when (not (fx= pos-after (full-rt-worker-ctx-live-kv-len st)))
      (set! (full-rt-worker-ctx-live-kv-rev st) '())
      (set! (full-rt-worker-ctx-live-kv-len st) 0)))
  (void))

(def (%full-rt-rpc-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order acquire-release))
      (display (string-append "[full-rt-rpc] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

;; Opcode 28 (`+op-idwr-full-warm+`)
(def (full-rt-worker-handle-warm! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (def ebuf (string->utf8 (let (os (open-output-string)) (display-exception e os) (get-output-string os))))
      (def elen (fxmin 1024 (u8vector-length ebuf)))
      (display "[full-rt-worker] warm error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "warm-error-reply" (lambda ()
        (%write-frame+payload! conn (%enc-frame +op-idwr-full-warm+ seq 2 [4 elen]) ebuf elen) (force-output conn))))
    (lambda ()
      (def slot   (max 1 (%get-u32 req 4)))
      (def async? (not (fx= (%get-u32 req 5) 0)))
      (def entry  (assv slot (.@ host profile-registry)))
      (if (not entry)
        (let (ebuf (string->utf8 (string-append "unknown worker slot=" (number->string slot) " (check KONTINUUM_MODELS_ROOT)")))
          (%write-frame+payload! conn (%enc-frame +op-idwr-full-warm+ seq 2 [4 (u8vector-length ebuf)]) ebuf (u8vector-length ebuf))
          (force-output conn))
        (let-values (((_act res)
                      (%feat silence-warm dispatch! %full-rt-silence-warm slot async?
                        (lambda ()
                          (def wres (full-rt-run-silence-warm-phases!
                                      host st slot entry close-moe-fn
                                      %full-rt-silence-warm %full-rt-active-turns %full-rt-rpc-step!))
                          (def rt-w (full-rt-worker-ctx-rt st))
                          (when (and rt-w (model-session-graph rt-w))
                            (full-rt-worker-trigger-quiescent-cold-trim! (model-session-graph rt-w) 1))
                          wres)
                        (lambda (ph)
                          (def rt  (full-rt-worker-ctx-rt st))
                          (def vs  (if rt (model-session-vocab-size rt) 0))
                          (def rss (quotient (host-os-port-footprint-kb) 1024))
                          [slot vs 1 rss ph]))))
          (host-port-write-subu8vector! (%enc-frame +op-idwr-full-warm+ seq 1 res) 0 64 conn)
          (force-output conn))))))

;; Opcode 25 (`+op-idwr-full-prefill+`)
(def (full-rt-worker-handle-prefill! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] prefill error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "prefill-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn) (force-output conn))))
    (lambda ()
      (def slot      (max 1 (%get-u32 req 4)))
      (def plen      (%get-u32 req 5))
      (def pbuf      (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
      (def turns-str (if pbuf (utf8->string pbuf) ""))
      (def entry     (assv slot (.@ host profile-registry)))
      (if (not entry)
        (begin (host-console-displayln "[full-rt-worker] unknown slot=" slot (host-console-error-port))
               (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn) (force-output conn))
        (begin
          (%feat silence-warm enter-live-turn! %full-rt-silence-warm)
          (try
            (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
              (def t0   (full-rt-slot-now-us))
              (def gguf (list-ref (cdr entry) 1))
              (full-rt-ensure-slot-session-locked! host st slot gguf close-moe-fn %full-rt-silence-warm %full-rt-rpc-step!)
              (full-rt-ensure-slot-backend-locked! st (resolve-decode-strategy "tree-spec") #f)
              (let-values (((ntoks _saved) (%feat idwr-span-stream begin-chat-lcp-locked! st turns-str)))
                (def rt  (full-rt-worker-ctx-rt st))
                (def vs  (model-session-vocab-size rt))
                (def dt  (max 1 (- (full-rt-slot-now-us) t0)))
                (def rss (quotient (host-os-port-footprint-kb) 1024))
                (if (<= ntoks 0)
                  (begin (display (string-append "[full-rt-worker] begin-chat failed ntoks=" (number->string ntoks) "\n") (host-console-error-port))
                         (force-output (host-console-error-port))
                         (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn))
                  (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 1 [slot vs ntoks dt rss]) 0 64 conn))
                (force-output conn)))
            (finally (%feat silence-warm leave-live-turn! %full-rt-silence-warm))))))))

;; Opcode 26 (`+op-idwr-full-step+`)
(def (full-rt-worker-handle-step! host st conn req seq)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] step error: " (host-console-error-port)) (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "step-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn) (force-output conn))))
    (lambda ()
      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
        (%feat idwr-span-stream drain-evict-locked! st)
        (full-rt-refresh-open-breaker-locked!)
        (def rt (full-rt-worker-ctx-rt st))
        (if (or (not rt) (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget))))
          (begin (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn) (force-output conn))
          (let ()
            (def temp   (exact->inexact (/ (%get-u32 req 4) 1000.0)))
            (def seed   (%get-u32 req 5))
            (def in-tok (:- (model-session-next-input-tok rt) :fixnum))
            (def out-u8 (make-u8vector 256 0))
            (def out-u4 (make-u32vector 4 0))
            (def plen   (:- (residency-wave-guard-execute!
                              (lambda () (model-session-next-piece! rt temp seed out-u8 out-u4))
                              (lambda (_d) -99) #f 'primary-gen) :fixnum))
            (def rss    (quotient (host-os-port-footprint-kb) 1024))
            (if (< plen 0)
              (begin (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn) (force-output conn))
              (let (hdr (%enc-frame +op-idwr-full-step+ seq 1
                          [(u32vector-ref out-u4 0) (u32vector-ref out-u4 1)
                           (u32vector-ref out-u4 2) (u32vector-ref out-u4 3) plen rss]))
                (set! (full-rt-worker-ctx-live-kv-rev st) (cons in-tok (full-rt-worker-ctx-live-kv-rev st)))
                (set! (full-rt-worker-ctx-live-kv-len st) (fx1+ (full-rt-worker-ctx-live-kv-len st)))
                (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
                (%write-frame+payload! conn hdr out-u8 plen)
                (force-output conn)))))))))
