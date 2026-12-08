Not run yet
Docs: https://antseed.com/docs/commands/ and https://antseed.com/docs/flags/ (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/

# Use TensorFactory through AntSeed

AntSeed runs a local buyer proxy on your machine that pays sellers on the AntSeed network. These steps pin it to the
TensorFactory seller.

1. Install the buyer CLI (Node 20 or newer):

   ```sh
   npm install -g @antseed/cli
   ```

2. Start the buyer pinned to our peer:

   ```sh
   antseed buyer start --peer 73e84bea43721a4d7793b8537984e476f08ab9ba
   ```

   On a buyer that is already running, pin it with
   `antseed buyer connection set --peer 73e84bea43721a4d7793b8537984e476f08ab9ba`.

3. Use the port the buyer prints. It prints `OPENAI_BASE_URL=http://localhost:<port>/v1` and
   `ANTHROPIC_BASE_URL=http://localhost:<port>`. The default port is 8377. Set `BASE_URL` to the one your tool
   wants. The proxy listens on localhost only and needs no real key, so put any dummy value in `API_KEY`.

4. Type the model id. The proxy's model list shows the whole network, not our peer, so do not pick from it. AntSeed
   ids are the seller's own and differ from the ids in `GET https://api.tensorfactory.ai/v1/models`. The free model, from our notes
   dated 2026-12-07, is `gemma-4-26b-a4b-it`.

5. For paid models, deposit USDC:

   ```sh
   antseed buyer deposit
   ```

   It shows a funding address and QR code. Check your balance with `antseed buyer balance`. No paid model has been
   run end to end through AntSeed yet.

The free model has a limit set by the seller on AntSeed: 100 requests per buyer address per 24 hours, from our
notes dated 2026-12-07 (a 429 `free_tier_exhausted` reply). This is an AntSeed limit, not a TensorFactory API limit.
One small agent task used 3 requests, so it covers a quick check, not daily agent use.
