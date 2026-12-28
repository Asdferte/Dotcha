import { readFileSync } from "node:fs";
import { test } from "node:test";
import assert from "node:assert/strict";
const code = readFileSync(new URL("../DotGlasses/Vision/Visual.js", import.meta.url), "utf8");
const run = new (async () => {}).constructor("action","target","operation","payload","location","window","fetch",code);
const target = { workspace:"a", id:"dot", thread:"t" };
const defaultProfile = { id:"dot", messaging_room_id:"room", active_root_thread_id:"t" };
const window = {};
window.top = window;
const image = "/9j/2Q==";
const input = { question:"안경으로 읽어 줘", room:"room", file:"f1" };

function client({profile = defaultProfile, account = "a", response, origin = "https://chatgpt.com"} = {}) {
    const traffic = [];
    async function fetch(path, options) {
        assert.equal(options.redirect,"error");
        assert.equal(options.mode,"same-origin");
        assert.equal(options.credentials,"same-origin");
        if (path === "/api/auth/session") return Response.json({accessToken:"test", account:{id:account}});
        assert.equal(options.headers.Authorization,"Bearer test");
        if (path === "/backend-api/tbo/dot") return Response.json(profile);
        traffic.push({path, options});
        return response?.(options) ?? Response.json({});
    }
    const request = (action, payload) => run(action, target, "id1", payload, {origin}, window, fetch);
    return {traffic, request};
}

test("one JPEG to exact room, no session or upload details returned", async () => {
    const c = client({response:()=>Response.json({id:"f1", upload_url:"https://example.org", token:"secret"})});
    assert.deepEqual(await c.request("upload",{image}),{room:"room",file:"f1"});
    assert.equal(c.traffic.length,1);
    const {path,options} = c.traffic[0];
    assert.equal(path,"/backend-api/messaging/rooms/room/files");
    assert.equal(options.method,"POST");
    assert.equal(options.headers["Content-Type"],undefined);
    assert.deepEqual([...options.body.keys()],["file"]);
    assert.equal(options.body.get("file").type,"image/jpeg");
});

test("workspace, dot, room or root thread drift blocks writes", async () => {
    for (const options of [{account:"b"}, ...[{active_root_thread_id:"other"}, {id:"other"}, {messaging_room_id:"../x"},
        {messaging_room_id:"other"}].map(x=>({profile:{...defaultProfile,...x}}))]) {
        const c=client(options);
        assert.equal((await c.request("post",input)).error,"changed");
        assert.equal(c.traffic.length,0);
    }
    const other = client({origin:"https://foo.example"});
    assert.equal((await other.request("upload",{image})).error,"login");
    assert.equal(other.traffic.length,0);
});

test("question uses one attachment and stable request id", async () => {
    const c=client({response:()=>Response.json({id:"m1",content:{attachments:[{file_id:"f1"}]}})});
    assert.deepEqual(await c.request("post",input),{room:"room",id:"m1",confirmed:true});
    assert.equal(c.traffic.length,1);
    assert.equal(c.traffic[0].path,"/backend-api/messaging/rooms/room/messages");
    const body=JSON.parse(c.traffic[0].options.body);
    assert.equal(body.request_id,body.idempotency_token);
    assert.deepEqual(body.content,{text:input.question,attachments:[{type:"file",file_id:"f1"}]});
});

test("ambiguous delivery is never automatically retried", async () => {
    for (const response of [()=>Response.json({}),()=>new Response(null,{status:503}),()=>{throw new Error("test");}]) {
        const c=client({response});
        assert.deepEqual(await c.request("post",input),{error:"uncertain"});
        assert.equal(c.traffic.length,1);
    }
    const partial = client({response:()=>Response.json({id:"m1"})});
    assert.equal((await partial.request("post",input)).confirmed,false);
});

test("ignore messages outside room or directly linked to a different turn", async () => {
    const msg = {role:"assistant",id:"m2",content:{text:"answer"},reply_to_message_id:"m1"};
    const c=client({response:()=>Response.json({items:[
        {...msg,room_id:"another",text:"bad"}, {...msg,reply_to_message_id:"old"},
        {...msg,role:"user"}, msg
    ]})});
    assert.deepEqual(await c.request("reply",{room:"room",message:"m1"}),{text:"answer",linked:true});
    assert.equal(c.traffic[0].path,"/backend-api/messaging/rooms/room/messages?limit=32&after=m1");
    const unrelated=client({response:()=>Response.json({items:[{...msg,reply_to_message_id:null}]})});
    assert.equal((await unrelated.request("reply",{room:"room",message:"m1"})).linked,false);
});

test("cancellation aborts upload and blocks duplicate work", async () => {
    const c=client({response:({signal})=>new Promise((_,reject)=>signal.addEventListener("abort",reject))});
    const pending=c.request("upload",{image});
    await new Promise(resolve=>setImmediate(resolve));
    assert.deepEqual(await c.request("upload",{image}),{error:"format"});
    await c.request("cancel",{});
    assert.equal((await pending).error,"network");
    assert.equal(c.traffic.length,1);
    assert.equal(globalThis.dotVisualRequests.size,0);
});

test("expired background requests never start upload or post after unlock", async () => {
    const c=client();
    for (const expires of ["invalid", String(Date.now() - 1000)]) {
        assert.deepEqual(await c.request("upload",{image,expires}),{error:"expired"});
        assert.deepEqual(await c.request("post",{...input,expires}),{error:"expired"});
    }
    assert.equal(c.traffic.length,0);
});

test("preflight is read-only and single-use, always recheck account and revalidate post", async () => {
    const paths = [];
    let room = "room";
    const fetch = async (path, {method}) => {
        paths.push(path);
        if (path === "/api/auth/session") return Response.json({accessToken:"test", account:{id:"a"}});
        if (path === "/backend-api/tbo/dot") return Response.json({...defaultProfile, messaging_room_id:room});
        assert.equal(method,"POST");
        assert.ok(path.endsWith("/files"));
        return Response.json({id:"f1"});
    };
    const call = (action,payload) => run(action,target,"one",payload,{origin:"https://chatgpt.com"},window,fetch);
    const ready = await call("prepare",{measure:"1"});
    assert.deepEqual(Object.keys(ready).sort(), ["ready","timing"]);
    assert.equal(paths.length,1);
    const file = await call("upload",{image,measure:"1"});
    assert.equal(file.timing.parallel,true);
    assert.equal(paths.filter(x=>x.endsWith("/session")).length,2);
    assert.equal(paths.filter(x=>x.endsWith("/dot")).length,1);
    assert.equal(globalThis.dotVisualRooms.size,1);
    room = "other";
    assert.equal((await call("post",input)).error,"changed");
    assert.equal(paths.filter(p=>p.endsWith("/messages")).length,0);
});

test("prepared room cannot bypass cancellation, changed workspace or expiry", async () => {
    const c = client();
    const other = client({account:"b"});
    await c.request("prepare",{});
    assert.equal((await other.request("upload",{image,room:"room"})).error,"changed");
    assert.equal(other.traffic.length,0);
    await c.request("prepare",{});
    await c.request("cancel",{});
    assert.equal(globalThis.dotVisualRooms.size,0);
    const moved = client({profile:{...defaultProfile, active_root_thread_id:"other"}});
    assert.equal((await moved.request("upload",{image})).error,"changed");
    await c.request("prepare",{});
    globalThis.dotVisualRooms.get("id1").until = Date.now()-1;
    assert.equal((await moved.request("upload",{image})).error,"changed");
    assert.equal(moved.traffic.length,0);
});

test("room validation runs alongside session and rejects a thread switch before upload", async () => {
    let authCount = 0, profileCount = 0, writes = 0, release;
    const blocked = new Promise(resolve => { release = resolve; });
    const fetch = async (path, {method}) => {
        if (method !== "GET") { writes++; return Response.json({id:"unexpected"}); }
        if (path.endsWith("/session")) {
            if (++authCount === 2) await blocked;
            return Response.json({accessToken:"test", account:{id:"a"}});
        }
        profileCount++;
        return Response.json({...defaultProfile, active_root_thread_id:"moved"});
    };
    const call = (action, payload) => run(action,target,"pair",payload,{origin:"https://chatgpt.com"},window,fetch);
    await call("prepare",{});
    const uploading = call("upload",{image, measure:"1"});
    await new Promise(resolve=>setImmediate(resolve));
    assert.equal(authCount,2);
    assert.equal(profileCount,1);
    assert.equal(writes,0);
    release();
    assert.equal((await uploading).error,"changed");
    assert.equal(writes,0);
    assert.equal(globalThis.dotVisualRooms.size,0);
});

test("same-operation cancellation during parallel validation prevents all writes", async () => {
    let awaiting = false, writes = 0;
    const fetch = async (path, {method,signal}) => {
        if (method !== "GET") { writes++; return Response.json({id:"unexpected"}); }
        if (path.endsWith("/session")) return Response.json({accessToken:"test", account:{id:"a"}});
        awaiting = true;
        return new Promise((_,reject)=>signal.addEventListener("abort",reject,{once:true}));
    };
    const call = (action, payload) => run(action,target,"pause",payload,{origin:"https://chatgpt.com"},window,fetch);
    await call("prepare",{});
    const sending = call("upload",{image, measure:"1"});
    await new Promise(resolve=>setImmediate(resolve));
    assert.ok(awaiting);
    await call("cancel",{});
    assert.equal((await sending).error,"network");
    assert.equal(writes,0);
    assert.equal(globalThis.dotVisualRooms.size,0);
    assert.equal(globalThis.dotVisualRequests.size,0);
});

test("expired profile credentials permit one fresh read but never repeat a write", async () => {
    const reads = [], writes = [];
    let sessions = 0;
    const fetch = async (path, {method,headers}) => {
        if (path.endsWith("/session")) return Response.json({accessToken:"key"+(++sessions), account:{id:"a"}});
        if (method === "GET") {
            reads.push(headers.Authorization);
            await Promise.resolve();
            if (headers.Authorization !== "Bearer key"+sessions) return new Response(null,{status:401});
            return Response.json(defaultProfile);
        }
        writes.push([path,headers.Authorization]);
        return path.endsWith("/files") ? Response.json({id:"f1"}) : new Response(null,{status:503});
    };
    const call = (action,payload) => run(action,target,"refresh",payload,{origin:"https://chatgpt.com"},window,fetch);
    await call("prepare",{});
    // Reject the old credential when its response arrives, even if that GET began first.
    const uploaded = await call("upload",{image,measure:"1"});
    assert.equal(uploaded.file,"f1");
    assert.deepEqual(await call("post",input),{error:"uncertain"});
    assert.deepEqual(reads,["Bearer key1","Bearer key2","Bearer key2","Bearer key3"]);
    assert.deepEqual(writes,[["/backend-api/messaging/rooms/room/files","Bearer key2"],
                             ["/backend-api/messaging/rooms/room/messages","Bearer key3"]]);
    assert.equal(globalThis.dotVisualRooms.size,0);
});

test("a changed attachment between upload and message is rejected locally", async () => {
    const c = client({response:()=>Response.json({id:"f1"})});
    const uploaded = await c.request("upload",{image,measure:"1"});
    assert.equal(uploaded.file,"f1");
    assert.deepEqual(await c.request("post",{...input,file:"other"}),{error:"changed"});
    assert.equal(c.traffic.length,1);
    assert.equal(globalThis.dotVisualRooms.size,0);
});

test("one photo takes seven requests, with two parallel checks before each of two writes", async () => {
    const paths = [], checks = [];
    let inflight = 0;
    const fetch = async (path, {method}) => {
        paths.push(path.split("/").at(-1));
        if (method === "GET") {
            checks.push(++inflight);
            await new Promise(resolve => setImmediate(resolve));
            --inflight;
            return path.endsWith("/session")
                ? Response.json({accessToken:"private", account:{id:"a"}})
                : Response.json(defaultProfile);
        }
        assert.equal(inflight,0);
        return path.endsWith("/files") ? Response.json({id:"f1"}) :
            Response.json({id:"m1", content:{attachments:[{file_id:"f1"}]}});
    };
    const call = (action,payload) => run(action,target,"single",payload,{origin:"https://chatgpt.com"},window,fetch);
    const ready = await call("prepare",{});
    const uploaded = await call("upload",{image,measure:"1"});
    const sent = await call("post",{...input,measure:"1"});
    assert.equal(sent.confirmed,true);
    assert.deepEqual(paths,["session","dot","session","files","dot","session","messages"]);
    assert.deepEqual(checks,[1,1,2,1,2]);
    assert.deepEqual([ready,uploaded,sent].map(r => r.timing.parallel),[false,true,true]);
    assert.ok(!JSON.stringify([ready,uploaded,sent]).includes("private"));
    assert.equal(globalThis.dotVisualRooms.size,0);
    assert.equal(globalThis.dotVisualRequests.size,0);
});

test("deadline elapsing during validation blocks the subsequent write", async t => {
    t.mock.timers.enable({apis:["Date"], now:1000});
    const paths = [];
    const fetch = async path => {
        paths.push(path);
        if (path.endsWith("/session")) return Response.json({accessToken:"test", account:{id:"a"}});
        // Both GETs have started before the network returns the profile.
        await new Promise(resolve => setImmediate(resolve));
        t.mock.timers.tick(1001);
        return Response.json(defaultProfile);
    };
    const call = (action,payload) => run(action,target,"late",payload,{origin:"https://chatgpt.com"},window,fetch);
    await call("prepare",{expires:"2000"});
    assert.deepEqual(await call("upload",{image,expires:"2000"}),{error:"expired"});
    assert.equal(paths.length,3);
    assert.ok(paths.every(path => !path.endsWith("/files")));
    assert.equal(globalThis.dotVisualRooms.size,0);
    assert.equal(globalThis.dotVisualRequests.size,0);
});
