<* The part of the Lua 5.4 C API c3ro uses (REQ-LUA-001). The C sources are in vendor/lua. *>
module c3ro::lua;

alias State = void;
alias CFn = fn CInt(State* l);

const CInt OK = 0;
const CInt MULTRET = -1;
const CInt TNIL = 0;
const CInt TBOOLEAN = 1;
const CInt TNUMBER = 3;
const CInt TSTRING = 4;
const CInt TTABLE = 5;

extern char lua_ident @local; // first byte of "$LuaVersion: Lua 5.4.9  Copyright ..."

extern fn State* new_state() @cname("luaL_newstate");
extern fn void open_libs(State* l) @cname("luaL_openlibs");
extern fn void close(State* l) @cname("lua_close");
extern fn CInt load_buffer(State* l, char* buff, usz size, ZString name, ZString mode = null) @cname("luaL_loadbufferx");
extern fn void where(State* l, CInt level) @cname("luaL_where");
extern fn void concat(State* l, CInt n) @cname("lua_concat");
extern fn CInt pcall(State* l, CInt nargs, CInt nresults, CInt msgh, iptr ctx = 0, void* k = null) @cname("lua_pcallk");
extern fn CInt error(State* l) @cname("lua_error");
extern fn CInt get_top(State* l) @cname("lua_gettop");
extern fn void set_top(State* l, CInt idx) @cname("lua_settop");
extern fn CInt type(State* l, CInt idx) @cname("lua_type");
extern fn ZString type_name(State* l, CInt tp) @cname("lua_typename");
extern fn char* to_lstring(State* l, CInt idx, usz* len) @cname("lua_tolstring");
extern fn CInt to_boolean(State* l, CInt idx) @cname("lua_toboolean");
extern fn ulong raw_len(State* l, CInt idx) @cname("lua_rawlen");
extern fn CInt raw_geti(State* l, CInt idx, long n) @cname("lua_rawgeti");
extern fn void raw_seti(State* l, CInt idx, long n) @cname("lua_rawseti");
extern fn CInt next(State* l, CInt idx) @cname("lua_next");
extern fn CInt get_field(State* l, CInt idx, ZString k) @cname("lua_getfield");
extern fn void set_field(State* l, CInt idx, ZString k) @cname("lua_setfield");
extern fn void set_global(State* l, ZString name) @cname("lua_setglobal");
extern fn CInt get_global(State* l, ZString name) @cname("lua_getglobal");
extern fn void create_table(State* l, CInt narr = 0, CInt nrec = 0) @cname("lua_createtable");
extern fn void push_nil(State* l) @cname("lua_pushnil");
extern fn void push_boolean(State* l, CInt b) @cname("lua_pushboolean");
extern fn char* push_lstring(State* l, char* s, usz len) @cname("lua_pushlstring");
extern fn void push_cclosure(State* l, CFn f, CInt n = 0) @cname("lua_pushcclosure");
extern fn char* check_lstring(State* l, CInt arg, usz* len) @cname("luaL_checklstring");
extern fn void check_type(State* l, CInt arg, CInt t) @cname("luaL_checktype");

fn void pop(State* l, CInt n) => set_top(l, -n - 1);
fn void push_string(State* l, String s) => (void)push_lstring(l, s.ptr, s.len);

<* The string at `idx` (a view into Lua memory, valid while the value stays on the stack); "" for non-strings. *>
fn String to_string(State* l, CInt idx)
{
	if (type(l, idx) != TSTRING && type(l, idx) != TNUMBER) return "";
	usz len;
	char* p = to_lstring(l, idx, &len);
	return (String)p[:len];
}

<* `luaL_checklstring` as a String view. Raises a Lua error (longjmp) when the argument is not a string. *>
fn String check_string(State* l, CInt arg)
{
	usz len;
	char* p = check_lstring(l, arg, &len);
	return (String)p[:len];
}

<*
 Raise a Lua error "<chunk>:<line>: <msg>". Never returns: it longjmps out of the C function, so call it with no `defer`
 or `@pool` open.
*>
fn CInt raise(State* l, String msg)
{
	where(l, 1);
	push_string(l, msg);
	concat(l, 2);
	return error(l);
}

<* "Lua 5.4.9" *>
fn String version()
{
	String ident = ((ZString)&lua_ident).str_view();
	ident = ident["$LuaVersion: ".len..];
	return ident[:ident.index_of("  ") ?? ident.len];
}
