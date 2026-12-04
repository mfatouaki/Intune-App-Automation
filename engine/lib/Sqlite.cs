// Uses the Windows SQLite component, not an external service or NuGet package.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
namespace AppForgeGui {
    public sealed class DbResult {
        public List<Dictionary<string, object>> Rows = new List<Dictionary<string, object>>();
        public int Changes;
    }
    public sealed class DbOperation {
        public string Sql;
        public Hashtable Parameters;
        public int RequiredChanges = -1;
    }
    public static class Sqlite {
        const string Dll = "winsqlite3.dll";
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)] static extern int sqlite3_open16(string path, out IntPtr db);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_busy_timeout(IntPtr db,int ms);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_prepare_v2(IntPtr db,byte[] sql,int size,out IntPtr stmt,IntPtr tail);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr stmt);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr stmt);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_errmsg(IntPtr db);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_parameter_index(IntPtr stmt,byte[] name);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_text(IntPtr stmt,int index,byte[] value,int bytes,IntPtr destructor);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_null(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_int64(IntPtr stmt,int index,long value);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_count(IntPtr stmt);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_name(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_type(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_bytes(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern long sqlite3_column_int64(IntPtr stmt,int index);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_changes(IntPtr db);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_exec(IntPtr db,byte[] sql,IntPtr callback,IntPtr arg,out IntPtr error);
        [DllImport(Dll, CallingConvention=CallingConvention.Cdecl)] static extern void sqlite3_free(IntPtr pointer);
        static byte[] Utf8(string value) { return Encoding.UTF8.GetBytes(value + "\0"); }
        static string Read(IntPtr value,int length) {
            if(value==IntPtr.Zero) return "";
            if(length<0) { length=0; while(Marshal.ReadByte(value,length)!=0) length++; }
            byte[] bytes=new byte[length]; Marshal.Copy(value,bytes,0,length); return Encoding.UTF8.GetString(bytes);
        }
        static void Exec(IntPtr db,string sql) {
            IntPtr error; int status=sqlite3_exec(db,Utf8(sql),IntPtr.Zero,IntPtr.Zero,out error);
            if(error!=IntPtr.Zero) sqlite3_free(error);
            if(status!=0) throw new InvalidOperationException("SQLite: " + Read(sqlite3_errmsg(db),-1));
        }
        static IntPtr Open(string path) {
            IntPtr db; int status=sqlite3_open16(path,out db);
            if(status!=0) { if(db!=IntPtr.Zero) sqlite3_close(db); throw new InvalidOperationException("Unable to open SQLite state."); }
            try { sqlite3_busy_timeout(db,10000); Exec(db,"PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL;"); return db; }
            catch { sqlite3_close(db); throw; }
        }
        public static void Initialize(string path,string schema) {
            IntPtr db=Open(path);
            try {
                Exec(db,"PRAGMA journal_mode=WAL;"); Exec(db,schema);
                var columns=Execute(db,"PRAGMA table_info(approvals)",null);
                bool requiresMigration=false;
                foreach(var column in columns.Rows) if(Convert.ToString(column["name"])=="test_id" && Convert.ToInt64(column["notnull"])==1) requiresMigration=true;
                if(requiresMigration) {
                    // Preserve existing approvals, VM evidence and publication references.
                    // Create a consistent SQLite backup before the atomic table migration.
                    string backup=System.IO.Path.Combine(System.IO.Path.GetDirectoryName(path),"approval-before-" + Guid.NewGuid().ToString("N").Substring(0,8) + ".sqlite");
                    Execute(db,"VACUUM INTO @backup",new Hashtable { { "backup",backup } });
                    Exec(db,"PRAGMA foreign_keys=OFF; BEGIN IMMEDIATE;");
                    try {
                        Exec(db,"CREATE TABLE approvals_pilot_migration(id TEXT PRIMARY KEY,release_id TEXT NOT NULL REFERENCES releases(id),test_id TEXT REFERENCES vm_tests(id),metadata_sha256 TEXT NOT NULL,approved_by TEXT NOT NULL,approved_at TEXT NOT NULL,revoked_at TEXT,reason TEXT NOT NULL);");
                        Exec(db,"INSERT INTO approvals_pilot_migration SELECT id,release_id,test_id,metadata_sha256,approved_by,approved_at,revoked_at,reason FROM approvals;");
                        Exec(db,"DROP TABLE approvals; ALTER TABLE approvals_pilot_migration RENAME TO approvals;");
                        if(Execute(db,"PRAGMA foreign_key_check",null).Rows.Count!=0) throw new InvalidOperationException("Approval migration would invalidate publication references.");
                        Exec(db,"COMMIT;");
                    } catch { Exec(db,"ROLLBACK;"); throw; }
                    finally { Exec(db,"PRAGMA foreign_keys=ON;"); }
                }
            } finally { sqlite3_close(db); }
        }
        static DbResult Execute(IntPtr db,string sql,Hashtable parameters) {
            IntPtr stmt=IntPtr.Zero;
            try {
                byte[] bytes=Utf8(sql);
                if(sqlite3_prepare_v2(db,bytes,bytes.Length,out stmt,IntPtr.Zero)!=0 || stmt==IntPtr.Zero) throw new InvalidOperationException("SQLite: " + Read(sqlite3_errmsg(db),-1));
                if(parameters!=null) foreach(DictionaryEntry pair in parameters) {
                    int index=sqlite3_bind_parameter_index(stmt,Utf8("@" + Convert.ToString(pair.Key)));
                    if(index==0) throw new ArgumentException("Unused SQL parameter.");
                    int status;
                    if(pair.Value==null) status=sqlite3_bind_null(stmt,index);
                    else if(pair.Value is int || pair.Value is long || pair.Value is bool) status=sqlite3_bind_int64(stmt,index,Convert.ToInt64(pair.Value));
                    else { byte[] value=Utf8(Convert.ToString(pair.Value)); status=sqlite3_bind_text(stmt,index,value,value.Length-1,new IntPtr(-1)); }
                    if(status!=0) throw new InvalidOperationException("Unable to bind SQL parameter.");
                }
                DbResult result=new DbResult(); int step;
                while((step=sqlite3_step(stmt))==100) {
                    Dictionary<string,object> row=new Dictionary<string,object>(StringComparer.OrdinalIgnoreCase);
                    for(int i=0;i<sqlite3_column_count(stmt);i++) {
                        int type=sqlite3_column_type(stmt,i);
                        row[Read(sqlite3_column_name(stmt,i),-1)]=type==5 ? null : type==1 ? (object)sqlite3_column_int64(stmt,i) : Read(sqlite3_column_text(stmt,i),sqlite3_column_bytes(stmt,i));
                    }
                    result.Rows.Add(row);
                }
                if(step!=101) throw new InvalidOperationException("SQLite: " + Read(sqlite3_errmsg(db),-1));
                result.Changes=sqlite3_changes(db); return result;
            } finally { if(stmt!=IntPtr.Zero) sqlite3_finalize(stmt); }
        }
        public static DbResult Run(string path,string sql,Hashtable parameters) {
            IntPtr db=Open(path); try { return Execute(db,sql,parameters); } finally { sqlite3_close(db); }
        }
        public static void Batch(string path,DbOperation[] operations) {
            IntPtr db=Open(path);
            try {
                Exec(db,"BEGIN IMMEDIATE;");
                try {
                    foreach(DbOperation operation in operations) {
                        DbResult result=Execute(db,operation.Sql,operation.Parameters);
                        if(operation.RequiredChanges>=0 && result.Changes!=operation.RequiredChanges) throw new InvalidOperationException("State changed concurrently; reload before continuing.");
                    }
                    Exec(db,"COMMIT;");
                } catch { Exec(db,"ROLLBACK;"); throw; }
            } finally { sqlite3_close(db); }
        }
    }
}
