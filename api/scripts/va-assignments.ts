// Once, by hand, after migration 151 is live: tells Value Aqar who has each of its open leads of the last 90 days.
//   node --import tsx scripts/va-assignments.ts           counts only, writes nothing
//   node --import tsx scripts/va-assignments.ts --send    writes them in the feed
// It uses the API's own database settings (one database or four). Running it again tells nothing twice. Prints counts only.
import { createDb } from '../src/db.ts';
import { resolveDomainUrls, createDbs, SPLIT_ENABLED } from '../src/db-split.ts';
import { createRouterDb } from '../src/db-router.ts';
import { tellCurrentAssignments } from '../src/modules/partner_leads.ts';

const dbs = createDbs(resolveDomainUrls(process.env).urls, (u) => createDb(u, 2));
try { console.log(JSON.stringify(await tellCurrentAssignments(createRouterDb(dbs, SPLIT_ENABLED), new Date(), process.argv.includes('--send')))); } catch (e: any) {
  console.error(String(e?.message ?? e)); process.exitCode = 1;
}
process.exit();
