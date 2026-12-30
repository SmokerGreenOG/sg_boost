# sg_boost

Configure vehicle contracts for a FiveM roleplay server using ESX and ox_inventory.

This is a FiveM server resource. Before staging it, check [the manifest](fxmanifest.lua) and [contract definitions](config.lua). Use a disposable server with matching vehicle models, inventory items and isolated storage. No live server test is implied.

```powershell
Select-String -Path fxmanifest.lua -Pattern 'es_extended|ox_inventory'
```

In a POSIX shell use `grep -E 'es_extended|ox_inventory' fxmanifest.lua`. Both names should appear. Start those resources before `ensure sg_boost` in a test server configuration. Review JSON persistence, optional SQL and webhook settings before testing a contract. Keep production records and webhook URLs private.

Report the contract class and sanitized reproduction steps. No standalone license file was found. Ask the owner before redistribution.

[Other projects from Sabine Codeworks](https://github.com/SmokerGreenOG/SmokerGreenOG)
