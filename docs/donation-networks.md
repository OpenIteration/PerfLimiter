# Donation networks: which one is preselected, and why

Checked 24 December 2026 against the public pages listed at the end. No payment was sent and no
address was looked up on a chain. Fees change; the app never prints a fee figure, the sender's
wallet shows the real one before anything is confirmed.

**Preselected: Bitcoin** (`btc`). USDC on Solana (`usdc-solana`) costs less for a small tip and is one click away,
but stays unselected until the first check at the end was made. The addresses in [`wallets.json`](../Resources/donate/wallets.json) are unchanged.

| Option | In the app | Fee for a small tip | What the sender needs | Notes |
|---|---|---|---|---|
| USDC on Solana | Yes | Base fee 5,000 lamports (0.000005 SOL) per signature, plus an optional priority fee | A little SOL | Stable value. If the receiving wallet has no USDC token account yet, one must be created with the transfer, which costs the creator a rent deposit on top of the fee. |
| USDC on Base | No (ETH on Base is) | Execution fee plus an Ethereum data fee, paid in ETH; usually small | A little ETH on Base | Needs the owner to approve it as a destination. |
| USDC on Polygon PoS | No | Base fee plus priority fee, paid in POL | A little POL | Needs an address from the owner. |
| USDC on Stellar | Paused | Very small, paid in XLM | A little XLM and a USDC trustline | Paused until the receiving account is activated. |
| USDC on Arc | Yes | Shown by the wallet | A wallet that supports Arc | Newer network, fewer wallets. |
| Litecoin | No | Usually very small, paid in LTC | LTC | Needs an address from the owner, and Litecoin address checks in `DonationKit`. |
| Bitcoin Lightning | No | Small routing fee | A Lightning wallet | A normal invoice is made by the receiver for one payment and expires (1 hour if nothing else is said), so one fixed QR picture does not work. A reusable form needs a service such as LNURL. |
| Bitcoin | Yes, preselected | Can be a large share of a small tip | BTC | Widely held. |
| USDT on TRON | Yes | Paid in TRX or energy, can be noticeable | TRX | Stable value. |
| ETH on Base / Ethereum, SOL, BNB | Yes | Base and Solana low, Ethereum mainnet often more than a small tip | The coin itself | Value moves with the coin. |

## Why USDC on Solana could be preselected

- It is already among the verified wallets (address, QR picture and read-back), so nothing new has
  to be trusted.
- The base fee is a small fixed number of lamports and does not grow with the amount.
- The amount is in dollars, so a $5 tip arrives as about $5.
- A Solana Pay link exists, so "Open in wallet" can fill in the address and amount.

One limit: Solana addresses have no checksum. The app can only check the length, the QR picture's
fingerprint and that the picture reads back as the listed address. The approved list in
`plwallets` is what guards against a changed address.

## For the owner before it is preselected

- Look in the receiving wallet that it already holds a USDC token account. Without one, the first
  sender pays the extra deposit and some wallets warn or refuse.
- New networks need an address from the owner. None was added here.

## Sources

- Solana fees: <https://solana.com/docs/core/fees>
- Associated token accounts: <https://www.solana-program.com/docs/associated-token-account>
- Base fees: <https://docs.base.org/base-chain/network-information/network-fees>
- Polygon PoS fees and gas token: <https://docs.polygon.technology/pos/concepts/transactions/eip-1559/>,
  <https://docs.polygon.technology/pos/get-started/building-on-polygon/>
- USDC contract list: <https://developers.circle.com/stablecoins/usdc-contract-addresses>
- Lightning invoice expiry: <https://github.com/lightning/bolts/blob/master/11-payment-encoding.md>
- Litecoin, Stellar, TRON, BNB and Arc fee wording was not checked against a primary page today.
