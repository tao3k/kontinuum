;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(http-plane +microkernel-gateway)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.))

(export MicrokernelGatewayPolicy.
        MicrokernelGatewayExports
        EnableMicrokernelGateway
        formal-requirements)

(def formal-requirements
  '("REQ-CART-1" "REQ-CART-2" "REQ-CART-3" "REQ-CART-4" "REQ-CART-5" "REQ-CART-6"
    "REQ-SUBW-1" "REQ-SUBW-2" "REQ-SUBW-3" "REQ-SUBW-4" "REQ-SUBW-5"
    "REQ-TRAP-1" "REQ-TRAP-2" "REQ-TRAP-3" "REQ-TRAP-4" "REQ-TRAP-5"
    "REQ-LOOK-1" "REQ-LOOK-2" "REQ-LOOK-3" "REQ-LOOK-4" "REQ-LOOK-5"
    "REQ-MICRO-1" "REQ-MICRO-2" "REQ-MICRO-3" "REQ-MICRO-4" "REQ-MICRO-5"
    "REQ-SUSP-1" "REQ-SUSP-2" "REQ-SUSP-3" "REQ-SUSP-4" "REQ-SUSP-5"
    "REQ-SERV-1" "REQ-SERV-2" "REQ-SERV-3" "REQ-SERV-4" "REQ-SERV-5"
    "REQ-BANK-1" "REQ-BANK-2" "REQ-BANK-3" "REQ-BANK-4" "REQ-BANK-5"
    "REQ-DSSC-1" "REQ-DSSC-2" "REQ-DSSC-3" "REQ-DSSC-4" "REQ-DSSC-5" "REQ-DSSC-6"))

(.def (MicrokernelGatewayPolicy. self [ShannonSourceChannelContractMixin.])
  feature-name:        'http-microkernel-gateway
  implementation-name: 'resumable-microkernel-and-head-bank-http-gateway
  zero-ulp-exact?:     #t)

(def MicrokernelGatewayExports
  (force-object
    (.o (feature := 'microkernel-gateway)
        (implementation := 'resumable-microkernel-and-head-bank-http-gateway)
        (policy := MicrokernelGatewayPolicy.)
        (formal-requirements := formal-requirements))))

(def (EnableMicrokernelGateway (inherited :~ object?))
  (.o (:: self inherited)
                 (microkernel-gateway := MicrokernelGatewayExports)))
