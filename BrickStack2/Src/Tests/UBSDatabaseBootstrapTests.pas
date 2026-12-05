unit UBSDatabaseBootstrapTests;

interface

uses
  TestFramework;

type
  TDatabaseBootstrapTests = class(TTestCase)
  published
    procedure CreatesAndReopensBrickStackSchema;
    procedure UpgradesVersionZeroDatabase;
    procedure UpgradesCopyOfVersionOneDatabasePreservingData;
    procedure UpgradesVersionThreeDatabase;
    procedure UpgradesVersionFourMergingLoosePartQuantities;
    procedure RollsBackFailedVersionFourMigration;
    procedure RejectsIncompatibleVersionZeroDatabase;
  end;

implementation

uses
  System.IOUtils,
  System.SysUtils,
  FireDAC.Comp.Client,
  FireDAC.Stan.Error,
  UBSAdminBootstrap,
  UBSDatabaseBootstrap;

function NewTestDirectory: string;
begin
  var Guid: TGUID;
  CreateGUID(Guid);
  Result := TPath.Combine(TPath.GetTempPath,
    'BrickStack2-' + GUIDToString(Guid));
  TDirectory.CreateDirectory(Result);
end;

procedure TDatabaseBootstrapTests.CreatesAndReopensBrickStackSchema;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  try
    InitializeBrickStackDatabase(DatabaseFile);
    InitializeBrickStackDatabase(DatabaseFile);

    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;

      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT COUNT(*) FROM sqlite_master WHERE type = ''table'' ' +
          'AND name NOT LIKE ''sqlite_%''';
        Query.Open;
        var TableCount := Query.Fields[0].AsInteger;
        CheckEquals(14, TableCount,
          'Fresh database should contain the version and user-data tables');

        Query.Close;
        Query.SQL.Text := 'SELECT COUNT(*) FROM BSSchemaVersions WHERE Version = 5';
        Query.Open;
        CheckEquals(1, Query.Fields[0].AsInteger,
          'Fresh schema should be recorded once');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.UpgradesVersionZeroDatabase;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  try
    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
    finally
      Connection.Free;
    end;

    InitializeBrickStackDatabase(DatabaseFile);

    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text := 'SELECT MAX(Version) FROM BSSchemaVersions';
        Query.Open;
        CheckEquals(5, Query.Fields[0].AsInteger,
          'An unversioned database should migrate to the current version');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.UpgradesCopyOfVersionOneDatabasePreservingData;
begin
  var TestDirectory := NewTestDirectory;
  var SourceDatabaseFile := TPath.Combine(TestDirectory, 'BrickStack-source.db');
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  var CatalogDatabaseFile := TPath.Combine(TestDirectory, 'rb.db');
  try
    InitializeBrickStackDatabase(SourceDatabaseFile);
    EnsureInitialAdmin(SourceDatabaseFile);

    var Query: TFDQuery;
    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := SourceDatabaseFile;
      Connection.Params.Values['ForeignKeys'] := 'Yes';
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'INSERT INTO BSCollections (ID, UserID, Name) ' +
          'VALUES (101, 1, ''Preserved collection'')';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSetLists (ID, CollectionID, Name, Description, ' +
          'UseInCollection, SortIndex) ' +
          'VALUES (201, 101, ''Preserved set list'', ''Description'', 1, 0)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSets (ID, BSSetListID, set_num, Built, ' +
          'HaveSpareParts, Notes) ' +
          'VALUES (301, 201, ''4200-1'', 1, 0, ''Preserved set notes'')';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSDBPartsInventory ' +
          '(ID, BSSetID, InventoryID, Part_num, color_id, is_spare, quantity) ' +
          'VALUES (401, 301, 1, ''3001'', 4, 0, 3)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSPartLists (ID, CollectionID, Name, SortIndex) ' +
          'VALUES (501, 101, ''Preserved part list'', 0)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSLooseParts ' +
          '(ID, BSPartListID, Part_num, color_id, quantity) ' +
          'VALUES (601, 501, ''3001'', 4, 7)';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP TABLE BSLoginFailures';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP TABLE BSRecoveryCodes';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP TABLE BSUserTotp';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP TABLE BSSessions';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP INDEX BSUsers_UserName_CI_IDX';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP INDEX BSLooseParts_ListPartColor_UQ_IDX';
        Query.ExecSQL;
        Query.SQL.Text := 'DELETE FROM BSSchemaVersions';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSchemaVersions (Version) VALUES (1)';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := CatalogDatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'CREATE TABLE sets (set_num TEXT PRIMARY KEY, name TEXT NOT NULL)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO sets (set_num, name) VALUES ' +
          '(''4200-1'', ''Catalog set one''), ' +
          '(''4200-2'', ''Catalog set two'')';
        Query.ExecSQL;
        Query.SQL.Text :=
          'CREATE TABLE parts (part_num TEXT PRIMARY KEY, name TEXT NOT NULL)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO parts (part_num, name) VALUES ' +
          '(''3001'', ''Catalog part one''), ' +
          '(''3002'', ''Catalog part two'')';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    TFile.Copy(SourceDatabaseFile, DatabaseFile);
    InitializeBrickStackDatabase(DatabaseFile);
    InitializeBrickStackDatabase(DatabaseFile);
    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT MAX(Version) FROM BSSchemaVersions), ' +
          '(SELECT COUNT(*) FROM BSUsers WHERE UserName = ''Admin''), ' +
          '(SELECT COUNT(*) FROM sqlite_master WHERE type = ''table'' ' +
          'AND name IN (''BSSessions'', ''BSLoginFailures'', ' +
          '''BSUserTotp'', ''BSRecoveryCodes'')), ' +
          '(SELECT COUNT(*) FROM BSSchemaVersions)';
        Query.Open;
        CheckEquals(5, Query.Fields[0].AsInteger,
          'Version one should migrate to current schema');
        CheckEquals(1, Query.Fields[1].AsInteger,
          'The user table must be preserved during migration');
        CheckEquals(4, Query.Fields[2].AsInteger,
          'The authentication and second-factor tables should be added');
        CheckEquals(5, Query.Fields[3].AsInteger,
          'Rerunning startup must not add duplicate schema versions');
        Query.Close;
        Query.SQL.Text :=
          'SELECT (SELECT Name FROM BSCollections WHERE ID = 101), ' +
          '(SELECT Name FROM BSSetLists WHERE ID = 201), ' +
          '(SELECT set_num FROM BSSets WHERE ID = 301), ' +
          '(SELECT quantity FROM BSDBPartsInventory WHERE ID = 401), ' +
          '(SELECT Name FROM BSPartLists WHERE ID = 501), ' +
          '(SELECT quantity FROM BSLooseParts WHERE ID = 601), ' +
          '(SELECT UserID FROM BSCollections WHERE ID = 101)';
        Query.Open;
        CheckEquals('Preserved collection', Query.Fields[0].AsString,
          'Collection data must survive schema upgrades');
        CheckEquals('Preserved set list', Query.Fields[1].AsString,
          'Set-list data must survive schema upgrades');
        CheckEquals('4200-1', Query.Fields[2].AsString,
          'Set identifiers must survive schema upgrades');
        CheckEquals(3, Query.Fields[3].AsInteger,
          'Saved set-inventory data must survive schema upgrades');
        CheckEquals('Preserved part list', Query.Fields[4].AsString,
          'Part-list data must survive schema upgrades');
        CheckEquals(7, Query.Fields[5].AsInteger,
          'Loose-part quantities must survive schema upgrades');
        CheckEquals(1, Query.Fields[6].AsInteger,
          'Collection ownership must survive schema upgrades');
        Query.Close;
        Query.SQL.Text :=
          'SELECT COUNT(*) FROM sqlite_master WHERE type = ''index'' ' +
          'AND name = ''BSUsers_UserName_CI_IDX''';
        Query.Open;
        CheckEquals(1, Query.Fields[0].AsInteger,
          'Version three should add case-insensitive username uniqueness');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := SourceDatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT MAX(Version) FROM BSSchemaVersions), ' +
          '(SELECT COUNT(*) FROM sqlite_master WHERE type = ''table'' ' +
          'AND name IN (''BSSessions'', ''BSLoginFailures'', ' +
          '''BSUserTotp'', ''BSRecoveryCodes'')), ' +
          '(SELECT Name FROM BSCollections WHERE ID = 101)';
        Query.Open;
        CheckEquals(1, Query.Fields[0].AsInteger,
          'Upgrading the copy must not change the source database version');
        CheckEquals(0, Query.Fields[1].AsInteger,
          'Upgrading the copy must not add tables to the source database');
        CheckEquals('Preserved collection', Query.Fields[2].AsString,
          'The original collection data must remain untouched');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := CatalogDatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT COUNT(*) FROM sets), ' +
          '(SELECT name FROM sets WHERE set_num = ''4200-1''), ' +
          '(SELECT COUNT(*) FROM parts), ' +
          '(SELECT name FROM parts WHERE part_num = ''3001'')';
        Query.Open;
        CheckEquals(2, Query.Fields[0].AsInteger,
          'Schema migration must leave catalog set rows intact');
        CheckEquals('Catalog set one', Query.Fields[1].AsString,
          'Schema migration must preserve stable catalog set identifiers');
        CheckEquals(2, Query.Fields[2].AsInteger,
          'Schema migration must leave catalog part rows intact');
        CheckEquals('Catalog part one', Query.Fields[3].AsString,
          'Schema migration must preserve stable catalog part identifiers');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.UpgradesVersionThreeDatabase;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  try
    InitializeBrickStackDatabase(DatabaseFile);
    EnsureInitialAdmin(DatabaseFile);

    var Query: TFDQuery;
    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text := 'DROP TABLE BSRecoveryCodes';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP TABLE BSUserTotp';
        Query.ExecSQL;
        Query.SQL.Text := 'DROP INDEX BSLooseParts_ListPartColor_UQ_IDX';
        Query.ExecSQL;
        Query.SQL.Text := 'DELETE FROM BSSchemaVersions';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSchemaVersions (Version) VALUES (3)';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    InitializeBrickStackDatabase(DatabaseFile);
    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT MAX(Version) FROM BSSchemaVersions), ' +
          '(SELECT COUNT(*) FROM BSUsers WHERE UserName = ''Admin''), ' +
          '(SELECT COUNT(*) FROM sqlite_master WHERE type = ''table'' ' +
          'AND name IN (''BSUserTotp'', ''BSRecoveryCodes''))';
        Query.Open;
        CheckEquals(5, Query.Fields[0].AsInteger);
        CheckEquals(1, Query.Fields[1].AsInteger);
        CheckEquals(2, Query.Fields[2].AsInteger);
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.UpgradesVersionFourMergingLoosePartQuantities;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  try
    InitializeBrickStackDatabase(DatabaseFile);
    EnsureInitialAdmin(DatabaseFile);

    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Params.Values['ForeignKeys'] := 'Yes';
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'DROP INDEX BSLooseParts_ListPartColor_UQ_IDX';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSCollections (UserID, Name) VALUES (1, ''Migration'')';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSPartLists (CollectionID, Name, SortIndex) ' +
          'VALUES (last_insert_rowid(), ''Parts'', 0)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSLooseParts ' +
          '(BSPartListID, Part_num, color_id, quantity) ' +
          'VALUES (last_insert_rowid(), ''3001'', 4, 2)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSLooseParts ' +
          '(BSPartListID, Part_num, color_id, quantity) ' +
          'SELECT BSPartListID, Part_num, color_id, 5 FROM BSLooseParts ' +
          'WHERE Part_num = ''3001''';
        Query.ExecSQL;
        Query.SQL.Text := 'DELETE FROM BSSchemaVersions';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSchemaVersions (Version) VALUES (4)';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    InitializeBrickStackDatabase(DatabaseFile);
    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT MAX(Version) FROM BSSchemaVersions), ' +
          '(SELECT quantity FROM BSLooseParts WHERE Part_num = ''3001''), ' +
          '(SELECT COUNT(*) FROM BSLooseParts WHERE Part_num = ''3001''), ' +
          '(SELECT COUNT(*) FROM sqlite_master WHERE type = ''index'' ' +
          'AND name = ''BSLooseParts_ListPartColor_UQ_IDX'')';
        Query.Open;
        CheckEquals(5, Query.Fields[0].AsInteger,
          'Version four should migrate to the current schema');
        CheckEquals(7, Query.Fields[1].AsInteger,
          'Migration should preserve the sum of duplicate quantities');
        CheckEquals(1, Query.Fields[2].AsInteger,
          'Migration should merge duplicate part and color rows');
        CheckEquals(1, Query.Fields[3].AsInteger,
          'Migration should install the unique part/color index');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.RollsBackFailedVersionFourMigration;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  try
    InitializeBrickStackDatabase(DatabaseFile);
    EnsureInitialAdmin(DatabaseFile);

    var Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Params.Values['ForeignKeys'] := 'Yes';
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text := 'DROP INDEX BSLooseParts_ListPartColor_UQ_IDX';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSCollections (UserID, Name) VALUES (1, ''Rollback'')';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSPartLists (CollectionID, Name, SortIndex) ' +
          'VALUES (last_insert_rowid(), ''Parts'', 0)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSLooseParts ' +
          '(BSPartListID, Part_num, color_id, quantity) ' +
          'VALUES (last_insert_rowid(), ''3001'', 4, 2)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSLooseParts ' +
          '(BSPartListID, Part_num, color_id, quantity) ' +
          'SELECT BSPartListID, Part_num, color_id, 5 FROM BSLooseParts ' +
          'WHERE Part_num = ''3001''';
        Query.ExecSQL;
        Query.SQL.Text := 'DELETE FROM BSSchemaVersions';
        Query.ExecSQL;
        Query.SQL.Text :=
          'INSERT INTO BSSchemaVersions (Version) VALUES (4)';
        Query.ExecSQL;
        Query.SQL.Text :=
          'CREATE INDEX BSLooseParts_ListPartColor_UQ_IDX ' +
          'ON BSLooseParts (ID)';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    var MigrationRejected := False;
    try
      InitializeBrickStackDatabase(DatabaseFile);
    except
      on E: EFDDBEngineException do
        MigrationRejected := True;
    end;
    Check(MigrationRejected,
      'A migration with a conflicting index should fail');

    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT MAX(Version), COUNT(*), SUM(quantity) ' +
          'FROM BSSchemaVersions, BSLooseParts WHERE Part_num = ''3001''';
        Query.Open;
        CheckEquals(4, Query.Fields[0].AsInteger,
          'A failed migration must not advance the schema version');
        CheckEquals(2, Query.Fields[1].AsInteger,
          'A failed migration must not delete duplicate rows');
        CheckEquals(7, Query.Fields[2].AsInteger,
          'A failed migration must not alter stored quantities');
        Query.Close;
        Query.SQL.Text :=
          'DROP INDEX BSLooseParts_ListPartColor_UQ_IDX';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    InitializeBrickStackDatabase(DatabaseFile);
    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT (SELECT MAX(Version) FROM BSSchemaVersions), ' +
          '(SELECT COUNT(*) FROM BSLooseParts WHERE Part_num = ''3001''), ' +
          '(SELECT SUM(quantity) FROM BSLooseParts WHERE Part_num = ''3001'')';
        Query.Open;
        CheckEquals(5, Query.Fields[0].AsInteger,
          'The migration should be retryable after the conflict is resolved');
        CheckEquals(1, Query.Fields[1].AsInteger,
          'The retried migration should merge duplicate part rows');
        CheckEquals(7, Query.Fields[2].AsInteger,
          'The retried migration should preserve total quantity');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

procedure TDatabaseBootstrapTests.RejectsIncompatibleVersionZeroDatabase;
begin
  var TestDirectory := NewTestDirectory;
  var DatabaseFile := TPath.Combine(TestDirectory, 'BrickStack.db');
  var Rejected := False;
  try
    var Connection := TFDConnection.Create(nil);
    var Query: TFDQuery;
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text := 'CREATE TABLE BSSetLists (ID INTEGER PRIMARY KEY)';
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;

    try
      InitializeBrickStackDatabase(DatabaseFile);
    except
      on Exception do
        Rejected := True;
    end;
    Connection := TFDConnection.Create(nil);
    try
      Connection.LoginPrompt := False;
      Connection.DriverName := 'SQLite';
      Connection.Params.Database := DatabaseFile;
      Connection.Connected := True;
      Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT COUNT(*) FROM sqlite_master WHERE type = ''table'' ' +
          'AND name = ''BSUsers''';
        Query.Open;
        CheckEquals(0, Query.Fields[0].AsInteger,
          'A failed version-zero migration must not leave partial BS2 tables');
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
    Check(Rejected,
      'An incompatible pre-versioned schema must fail without being adopted');
  finally
    TDirectory.Delete(TestDirectory, True);
  end;
end;

initialization
  RegisterTest(TDatabaseBootstrapTests.Suite);

end.
