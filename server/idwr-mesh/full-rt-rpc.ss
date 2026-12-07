;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Model Metal 3 Coherent Chat RPC Companion (`server/idwr-mesh/full-rt-rpc.ss`).
;;;   Runs declarative Gerbil Scheme Top-Level Model Modules (`models/mtl-graph/registry`)
;;;   over the model-agnostic Metal platform graph interface (`kont_mtl_graph_t`)
;;;   STRICTLY inside the Worker OS process so the Coordinator holds `0 MB` GPU
;;;   memory and `active_big_models <= 1` (unload-before-load).
;;;   Opcodes on the existing 64-byte `fast-rpc` TCP wire (`magic = #x4B4D4F45`):
;;;     - 25 (`+op-idwr-full-prefill+`): [64B header + N UTF-8 bytes turns_wire] -> [64B reply]
;;;     - 26 (`+op-idwr-full-step+`):    [64B header] -> [64B reply + M UTF-8 bytes piece]

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/models/mtl-graph/registry)

(export
  +op-idwr-full-prefill+
  +op-idwr-full-step+
  make-full-rt-worker-state
  full-rt-worker-close!
  full-rt-worker-active?
  full-rt-worker-handle-prefill!
  full-rt-worker-handle-step!
  remote-moe-full-prefill!
  remote-moe-full-step!)

(def +full-rpc-magic+       #x4B4D4F45)
(def +full-rpc-frame-bytes+ 64)
(def +op-idwr-full-prefill+ 25)
(def +op-idwr-full-step+    26)

(def (%put-u32! buf idx val)
  (let ((off (* idx 4))
        (v (bitwise-and (inexact->exact (max 0 val)) #xFFFFFFFF)))
    (u8vector-set! buf (+ off 0) (bitwise-and v #xFF))
    (u8vector-set! buf (+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! buf (+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! buf (+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (%get-u32 buf idx)
  (let ((off (* idx 4)))
    (+ (u8vector-ref buf (+ off 0))
       (arithmetic-shift (u8vector-ref buf (+ off 1)) 8)
       (arithmetic-shift (u8vector-ref buf (+ off 2)) 16)
       (arithmetic-shift (u8vector-ref buf (+ off 3)) 24))))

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

(def (%read-exact-bytes port n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (= got n)
        buf
        (let ((k (read-subu8vector buf got n port)))
          (if (or (not (number? k)) (<= k 0)) #f (lp (+ got k))))))))

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

;; Worker-side state: #(rt-ptr active-slot)
(def (make-full-rt-worker-state) (vector #f 0))

(def (full-rt-worker-active? st)
  (and (vector? st) (not (not (vector-ref st 0)))))

(def (full-rt-worker-close! st)
  (when (and (vector? st) (vector-ref st 0))
    (model-session-close! (vector-ref st 0))
    (vector-set! st 0 #f)
    (vector-set! st 1 0)))

(def (full-rt-worker-handle-prefill! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] prefill error: " (current-error-port))
      (display-exception e (current-error-port))
      (with-catch void (lambda ()
        (write-subu8vector (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (let* ((slot (max 1 (%get-u32 req 4)))
             (plen (%get-u32 req 5))
             (pbuf (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
             (turns-str (if pbuf (utf8->string pbuf) ""))
             (entry (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (displayln "[full-rt-worker] unknown slot=" slot (current-error-port))
            (write-subu8vector (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let* ((t0 (%now-us))
                 (cur-slot (vector-ref st 1))
                 (cur-rt   (vector-ref st 0))
                 (gguf     (list-ref (cdr entry) 1)))
            ;; Strict single-active-big-model invariant (`active_big <= 1`):
            ;; unload any sliding-MoE slab AND any different-slot full runtime before open!
            (when (or (not cur-rt) (not (= cur-slot slot)))
              (close-moe-fn)
              (let ((new-rt (open-model-session gguf 2048)))
                (unless new-rt (error "open-model-session failed" gguf))
                (vector-set! st 0 new-rt)
                (vector-set! st 1 slot)
                (set-box! (.@ host active-slot-box) slot)
                (set-box! (.@ host swap-cnt-box) (+ (unbox (.@ host swap-cnt-box)) 1))))
            (let* ((rt (vector-ref st 0))
                   (ntoks (model-session-begin-chat! rt turns-str))
                   (vs (model-session-vocab-size rt))
                   (dt (max 1 (- (%now-us) t0)))
                   (rss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
              (if (<= ntoks 0)
                (begin
                  (display "[full-rt-worker] begin-chat failed ntoks=" (current-error-port))
                  (display ntoks (current-error-port))
                  (newline (current-error-port))
                  (force-output (current-error-port))
                  (write-subu8vector (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn))
                (write-subu8vector
                  (%enc-frame +op-idwr-full-prefill+ seq 1 (list slot vs ntoks dt rss))
                  0 64 conn))
              (force-output conn))))))))

(def (full-rt-worker-handle-step! host st conn req seq)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] step error: " (current-error-port))
      (display-exception e (current-error-port))
      (with-catch void (lambda ()
        (write-subu8vector (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (let ((rt (vector-ref st 0)))
        (if (not rt)
          (begin
            (write-subu8vector (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let* ((temp (exact->inexact (/ (%get-u32 req 4) 1000.0)))
                 (seed (%get-u32 req 5))
                 (out-u8 (make-u8vector 256 0))
                 (out-u4 (make-u32vector 4 0))
                 (plen (model-session-next-piece! rt temp seed out-u8 out-u4))
                 (rss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
            (if (< plen 0)
              (begin
                (write-subu8vector (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
                (force-output conn))
              (let ((hdr (%enc-frame +op-idwr-full-step+ seq 1
                           (list (u32vector-ref out-u4 0)
                                 (u32vector-ref out-u4 1)
                                 (u32vector-ref out-u4 2)
                                 (u32vector-ref out-u4 3)
                                 plen
                                 rss))))
                (set-box! (.@ host step-cnt-box) (+ (unbox (.@ host step-cnt-box)) 1))
                (write-subu8vector hdr 0 64 conn)
                (when (> plen 0)
                  (write-subu8vector out-u8 0 plen conn))
                (force-output conn)))))))))

;; Coordinator-side RPC clients (0 MB GPU in Coordinator!)
(def (remote-moe-full-prefill! client slot turns-str)
  (let* ((seq (+ (unbox (.@ client seq-box)) 1))
         (_ (set-box! (.@ client seq-box) seq))
         (pbytes (string->utf8 turns-str))
         (plen (u8vector-length pbytes))
         (hdr (%enc-frame +op-idwr-full-prefill+ seq 0 (list slot plen)))
         (conn (open-tcp-client (list server-address: (.@ client host-addr)
                                      port-number: (.@ client tcp-port)))))
    (try
      (write-subu8vector hdr 0 64 conn)
      (when (> plen 0) (write-subu8vector pbytes 0 plen conn))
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
      (finally (with-catch void (lambda () (close-port conn)))))))

(def (remote-moe-full-step! client (temperature 0.0) (seed 42))
  (let* ((seq (+ (unbox (.@ client seq-box)) 1))
         (_ (set-box! (.@ client seq-box) seq))
         (tm (inexact->exact (round (* (max 0.0 temperature) 1000.0))))
         (hdr (%enc-frame +op-idwr-full-step+ seq 0 (list tm (max 1 seed))))
         (conn (open-tcp-client (list server-address: (.@ client host-addr)
                                      port-number: (.@ client tcp-port)))))
    (try
      (write-subu8vector hdr 0 64 conn)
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
      (finally (with-catch void (lambda () (close-port conn)))))))
