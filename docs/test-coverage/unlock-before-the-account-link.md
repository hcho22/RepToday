# Premium unlocks before the account link (`PaywallAccountLinkTests`)

A stand-in for the server holds its answer to the link, and the tests look at the Premium screen's model while it waits.
Opened from Progress, My workouts or the voice in Settings, a purchase and a restore have both unlocked Premium by then; opened from the Coach, neither has, and both unlock once the account is linked.
In every case exactly one signed transaction is linked.
The suite's older tests hold that a purchase carries the account's token, that a restore links, and that a failed link never blocks the unlock.
