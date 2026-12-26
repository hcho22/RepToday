# The Coach tab's first load

`CoachViewModelTests` ("Opening the tab waits for one server answer, not two"), with `MockCoachService` counting the requests for the conversation and `MockPremiumEntitlementService` and `HeldAnswer` holding the server's and StoreKit's answers back.

- A first load asks for the conversation while the Premium check is still out, shows nothing until the server says Premium, and asks only once.
- A free account asks for no conversation.
- A phone that says Premium for an account that does not hold it never shows the conversation it asked for.
- An early request that fails is sent again after the Premium check.
- A StoreKit read that hangs delays nothing, and its late answer asks for nothing.
- A return to the tab reads the conversation after the Premium check, so a card answered and a message sent meanwhile stay, and one run is logged once.

How long a live call takes is not covered.
