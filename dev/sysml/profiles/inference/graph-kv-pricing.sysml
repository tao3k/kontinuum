// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package InferenceProfilePricing {
    private import ScalarValues::*;
    calc def MayPublishPrice {
        doc /* The profile owner resolves the Interface binding and checks a complete
           declaration before publishing a fresh incarnation. A restoration of earlier
           values is another publication. The schema admits the three price slots. */
        in bindingOwner : Integer; in interfaceOwner : Integer; in slot : Integer;
        in literalValue : Integer; in numericLiteral : Boolean; in distinctSlots : Boolean;
        in expectedPublication : Integer; in livePublication : Integer; return : Boolean;
        bindingOwner >= 0 and bindingOwner == interfaceOwner and slot >= 0 and slot <= 2
            and numericLiteral and literalValue >= 0 and distinctSlots and
            expectedPublication >= 0 and expectedPublication == livePublication
    }

    calc def QuotePrice {
        doc /* Nonnegative policy weights multiply provider-owned work, transport
           and occupied page-ticks in the same comparison unit. -1 rejects the quote. */
        in work : Integer; in transfer : Integer; in pageTicks : Integer;
        in workPrice : Integer; in transferPrice : Integer; in rent : Integer;
        return : Integer;
        if work < 0 or transfer < 0 or pageTicks < 0 or workPrice < 0 or transferPrice < 0 or rent < 0 ? -1
        else work * workPrice + transfer * transferPrice + pageTicks * rent
    }
}
