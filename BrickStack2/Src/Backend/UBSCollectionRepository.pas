unit UBSCollectionRepository;

interface

uses
  System.SysUtils;

type
  TUserCollection = record
    ID: Integer;
    Name: string;
    IsPublic: Boolean;
  end;
  TUserCollections = TArray<TUserCollection>;

  TUserSetList = record
    ID: Integer;
    CollectionID: Integer;
    Name: string;
    Description: string;
    UseInCollection: Boolean;
    SortIndex: Integer;
  end;
  TUserSetLists = TArray<TUserSetList>;

  TCollectionSet = record
    ID: Integer;
    SetListID: Integer;
    SetNumber: string;
    Built: Boolean;
    HaveSpareParts: Boolean;
    Notes: string;
  end;
  TCollectionSets = TArray<TCollectionSet>;

  TUserPartList = record
    ID: Integer;
    CollectionID: Integer;
    Name: string;
    SortIndex: Integer;
  end;
  TUserPartLists = TArray<TUserPartList>;

  TLoosePart = record
    ID: Integer;
    PartListID: Integer;
    PartNumber: string;
    ColorID: Integer;
    Quantity: Integer;
  end;
  TLooseParts = TArray<TLoosePart>;

  ECollectionConflict = class(Exception);
  ECollectionItemNotFound = class(Exception);

  TUserCollectionRepository = class
  private
    FDatabaseFileName: string;
  public
    constructor Create(const ADatabaseFileName: string);
    function ListForUser(AUserID: Integer): TUserCollections;
    function TryGetForUser(AUserID, ACollectionID: Integer;
      out ACollection: TUserCollection): Boolean;
    function CreateForUser(AUserID: Integer; const AName: string): TUserCollection;
    function RenameForUser(AUserID, ACollectionID: Integer;
      const AName: string; out ACollection: TUserCollection): Boolean;
    function DeleteForUser(AUserID, ACollectionID: Integer): Boolean;
    function SetPublicForUser(AUserID, ACollectionID: Integer;
      AIsPublic: Boolean; out ACollection: TUserCollection): Boolean;
    function TryGetPublic(ACollectionID: Integer;
      out ACollection: TUserCollection): Boolean;
    function ListSetListsPublic(ACollectionID: Integer): TUserSetLists;
    function ListSetsPublic(ASetListID: Integer): TCollectionSets;
    function ListPartListsPublic(ACollectionID: Integer): TUserPartLists;
    function ListLoosePartsPublic(APartListID: Integer): TLooseParts;
    function ListSetListsForUser(AUserID, ACollectionID: Integer): TUserSetLists;
    function TryGetSetListForUser(AUserID, ASetListID: Integer;
      out ASetList: TUserSetList): Boolean;
    function CreateSetListForUser(AUserID, ACollectionID: Integer;
      const AName, ADescription: string;
      AUseInCollection: Boolean): TUserSetList;
    function UpdateSetListForUser(AUserID, ASetListID: Integer;
      const AName, ADescription: string; AUseInCollection: Boolean): Boolean;
    function DeleteSetListForUser(AUserID, ASetListID: Integer): Boolean;
    function ListSetsForUser(AUserID, ASetListID: Integer): TCollectionSets;
    function TryGetSetForUser(AUserID, ASetID: Integer;
      out ASet: TCollectionSet): Boolean;
    function CreateSetForUser(AUserID, ASetListID: Integer;
      const ASetNumber: string; ABuilt, AHaveSpareParts: Boolean;
      const ANotes: string): TCollectionSet;
    function UpdateSetForUser(AUserID, ASetID: Integer;
      ABuilt, AHaveSpareParts: Boolean; const ANotes: string): Boolean;
    function DeleteSetForUser(AUserID, ASetID: Integer): Boolean;
    function ListPartListsForUser(AUserID, ACollectionID: Integer): TUserPartLists;
    function TryGetPartListForUser(AUserID, APartListID: Integer;
      out APartList: TUserPartList): Boolean;
    function CreatePartListForUser(AUserID, ACollectionID: Integer;
      const AName: string): TUserPartList;
    function UpdatePartListForUser(AUserID, APartListID: Integer;
      const AName: string): Boolean;
    function DeletePartListForUser(AUserID, APartListID: Integer): Boolean;
    function ListLoosePartsForUser(AUserID, APartListID: Integer): TLooseParts;
    function TryGetLoosePartForUser(AUserID, ALoosePartID: Integer;
      out ALoosePart: TLoosePart): Boolean;
    function AddLoosePartForUser(AUserID, APartListID: Integer;
      const APartNumber: string; AColorID, AQuantity: Integer): TLoosePart;
    function SetLoosePartQuantityForUser(AUserID, ALoosePartID,
      AQuantity: Integer): Boolean;
    function DeleteLoosePartForUser(AUserID, ALoosePartID: Integer): Boolean;
  end;

implementation

uses
  System.IOUtils,
  System.Generics.Collections,
  System.SyncObjs,
  FireDAC.Comp.Client,
  FireDAC.Stan.Param;

var
  GLoosePartWriteLock: TCriticalSection;

constructor TUserCollectionRepository.Create(const ADatabaseFileName: string);
begin
  inherited Create;
  if ADatabaseFileName.Trim = '' then
    raise EArgumentException.Create('A BrickStack database path is required.');
  FDatabaseFileName := TPath.GetFullPath(ADatabaseFileName);
end;

function NewConnection(const ADatabaseFileName: string): TFDConnection;
begin
  Result := TFDConnection.Create(nil);
  try
    Result.LoginPrompt := False;
    Result.DriverName := 'SQLite';
    Result.Params.Database := ADatabaseFileName;
    Result.Params.Values['ForeignKeys'] := 'Yes';
    Result.Params.Values['SharedCache'] := 'No';
    GLoosePartWriteLock.Acquire;
    try
      Result.Connected := True;
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Result;
        Query.SQL.Text := 'PRAGMA busy_timeout = 10000';
        Query.Open;
      finally
        Query.Free;
      end;
    finally
      GLoosePartWriteLock.Release;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure ValidateUserID(AUserID: Integer);
begin
  if AUserID < 1 then
    raise EArgumentOutOfRangeException.Create('A valid user ID is required.');
end;

procedure ValidateRecordID(AID: Integer; const AName: string);
begin
  if AID < 1 then
    raise EArgumentOutOfRangeException.Create('A valid ' + AName + ' is required.');
end;

procedure ValidateSetListFields(const AName, ADescription: string);
begin
  if (AName.Trim = '') or (Length(AName.Trim) > 100) then
    raise EArgumentException.Create(
      'Set list name must contain between 1 and 100 characters.');
  if Length(ADescription) > 1000 then
    raise EArgumentException.Create('Set list description is too long.');
end;

procedure ValidateSetFields(const ASetNumber, ANotes: string);
begin
  if (ASetNumber.Trim = '') or (Length(ASetNumber.Trim) > 100) then
    raise EArgumentException.Create('A valid set number is required.');
  if Length(ANotes) > 2000 then
    raise EArgumentException.Create('Set notes are too long.');
end;

procedure ValidatePartListName(const AName: string);
begin
  if (AName.Trim = '') or (Length(AName.Trim) > 100) then
    raise EArgumentException.Create(
      'Part list name must contain between 1 and 100 characters.');
end;

procedure ValidateLoosePartFields(const APartNumber: string; AColorID,
  AQuantity: Integer);
const
  cMaximumLoosePartQuantity = 1000000;
begin
  if (APartNumber.Trim = '') or (Length(APartNumber.Trim) > 100) then
    raise EArgumentException.Create('A valid part number is required.');
  if AColorID < 0 then
    raise EArgumentOutOfRangeException.Create('A valid part color is required.');
  if (AQuantity < 1) or (AQuantity > cMaximumLoosePartQuantity) then
    raise EArgumentOutOfRangeException.CreateFmt(
      'Part quantity must be between 1 and %d.', [cMaximumLoosePartQuantity]);
end;

function SetListFromQuery(AQuery: TFDQuery): TUserSetList;
begin
  Result.ID := AQuery.FieldByName('ID').AsInteger;
  Result.CollectionID := AQuery.FieldByName('CollectionID').AsInteger;
  Result.Name := AQuery.FieldByName('Name').AsString;
  Result.Description := AQuery.FieldByName('Description').AsString;
  Result.UseInCollection := AQuery.FieldByName('UseInCollection').AsInteger <> 0;
  Result.SortIndex := AQuery.FieldByName('SortIndex').AsInteger;
end;

function CollectionSetFromQuery(AQuery: TFDQuery): TCollectionSet;
begin
  Result.ID := AQuery.FieldByName('ID').AsInteger;
  Result.SetListID := AQuery.FieldByName('BSSetListID').AsInteger;
  Result.SetNumber := AQuery.FieldByName('set_num').AsString;
  Result.Built := AQuery.FieldByName('Built').AsInteger <> 0;
  Result.HaveSpareParts := AQuery.FieldByName('HaveSpareParts').AsInteger <> 0;
  Result.Notes := AQuery.FieldByName('Notes').AsString;
end;

function PartListFromQuery(AQuery: TFDQuery): TUserPartList;
begin
  Result.ID := AQuery.FieldByName('ID').AsInteger;
  Result.CollectionID := AQuery.FieldByName('CollectionID').AsInteger;
  Result.Name := AQuery.FieldByName('Name').AsString;
  Result.SortIndex := AQuery.FieldByName('SortIndex').AsInteger;
end;

function LoosePartFromQuery(AQuery: TFDQuery): TLoosePart;
begin
  Result.ID := AQuery.FieldByName('ID').AsInteger;
  Result.PartListID := AQuery.FieldByName('BSPartListID').AsInteger;
  Result.PartNumber := AQuery.FieldByName('Part_num').AsString;
  Result.ColorID := AQuery.FieldByName('color_id').AsInteger;
  Result.Quantity := AQuery.FieldByName('quantity').AsInteger;
end;

function TUserCollectionRepository.ListForUser(AUserID: Integer): TUserCollections;
begin
  ValidateUserID(AUserID);
  var Collections := TList<TUserCollection>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT ID, Name, IsPublic FROM BSCollections ' +
          'WHERE UserID = :UserID ORDER BY ID';
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        while not Query.Eof do begin
          var Collection: TUserCollection;
          Collection.ID := Query.FieldByName('ID').AsInteger;
          Collection.Name := Query.FieldByName('Name').AsString;
          Collection.IsPublic := Query.FieldByName('IsPublic').AsInteger <> 0;
          Collections.Add(Collection);
          Query.Next;
        end;
        Result := Collections.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Collections.Free;
  end;
end;

function TUserCollectionRepository.TryGetForUser(AUserID, ACollectionID: Integer;
  out ACollection: TUserCollection): Boolean;
begin
  ValidateUserID(AUserID);
  if ACollectionID < 1 then
    raise EArgumentOutOfRangeException.Create(
      'A valid collection ID is required.');
  ACollection := Default(TUserCollection);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT ID, Name, IsPublic FROM BSCollections ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then begin
        ACollection.ID := Query.FieldByName('ID').AsInteger;
        ACollection.Name := Query.FieldByName('Name').AsString;
        ACollection.IsPublic := Query.FieldByName('IsPublic').AsInteger <> 0;
      end;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.CreateForUser(AUserID: Integer;
  const AName: string): TUserCollection;
begin
  ValidateUserID(AUserID);
  var Name := AName.Trim;
  if (Name = '') or (Length(Name) > 100) then
    raise EArgumentException.Create(
      'Collection name must contain between 1 and 100 characters.');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'INSERT INTO BSCollections (UserID, Name) ' +
        'VALUES (:UserID, :Name) ' +
        'ON CONFLICT(UserID, Name) DO NOTHING';
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ParamByName('Name').AsString := Name;
      Query.ExecSQL;
      if Query.RowsAffected <> 1 then
        raise ECollectionConflict.Create('A collection with this name already exists.');
      Query.SQL.Text :=
        'SELECT ID, Name, IsPublic FROM BSCollections ' +
        'WHERE ID = last_insert_rowid() AND UserID = :UserID';
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      if Query.Eof then
        raise Exception.Create('The created collection could not be read.');
      Result.ID := Query.FieldByName('ID').AsInteger;
      Result.Name := Query.FieldByName('Name').AsString;
      Result.IsPublic := Query.FieldByName('IsPublic').AsInteger <> 0;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.RenameForUser(AUserID, ACollectionID: Integer;
  const AName: string; out ACollection: TUserCollection): Boolean;
begin
  ValidateUserID(AUserID);
  if ACollectionID < 1 then
    raise EArgumentOutOfRangeException.Create(
      'A valid collection ID is required.');
  var Name := AName.Trim;
  if (Name = '') or (Length(Name) > 100) then
    raise EArgumentException.Create(
      'Collection name must contain between 1 and 100 characters.');

  ACollection := Default(TUserCollection);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE OR IGNORE BSCollections SET Name = :Name ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('Name').AsString := Name;
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Query.SQL.Text :=
        'SELECT ID, Name, IsPublic FROM BSCollections ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then begin
        ACollection.ID := Query.FieldByName('ID').AsInteger;
        ACollection.Name := Query.FieldByName('Name').AsString;
        ACollection.IsPublic := Query.FieldByName('IsPublic').AsInteger <> 0;
        if ACollection.Name <> Name then
          raise ECollectionConflict.Create(
            'A collection with this name already exists.');
      end;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.DeleteForUser(AUserID,
  ACollectionID: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'DELETE FROM BSCollections ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.SetPublicForUser(AUserID,
  ACollectionID: Integer; AIsPublic: Boolean;
  out ACollection: TUserCollection): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  ACollection := Default(TUserCollection);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE BSCollections SET IsPublic = :IsPublic ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('IsPublic').AsInteger := Ord(AIsPublic);
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Query.SQL.Text :=
        'SELECT ID, Name, IsPublic FROM BSCollections ' +
        'WHERE ID = :CollectionID AND UserID = :UserID';
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      if Query.Eof then
        Exit(False);
      ACollection.ID := Query.FieldByName('ID').AsInteger;
      ACollection.Name := Query.FieldByName('Name').AsString;
      ACollection.IsPublic := Query.FieldByName('IsPublic').AsInteger <> 0;
      Result := True;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.TryGetPublic(ACollectionID: Integer;
  out ACollection: TUserCollection): Boolean;
begin
  ValidateRecordID(ACollectionID, 'collection ID');
  ACollection := Default(TUserCollection);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT ID, Name, IsPublic FROM BSCollections ' +
        'WHERE ID = :CollectionID AND IsPublic = 1';
      Query.ParamByName('CollectionID').AsInteger := ACollectionID;
      Query.Open;
      Result := not Query.Eof;
      if Result then begin
        ACollection.ID := Query.FieldByName('ID').AsInteger;
        ACollection.Name := Query.FieldByName('Name').AsString;
        ACollection.IsPublic := True;
      end;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.ListSetListsPublic(
  ACollectionID: Integer): TUserSetLists;
begin
  ValidateRecordID(ACollectionID, 'collection ID');
  var Lists := TList<TUserSetList>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT l.ID, l.CollectionID, l.Name, l.Description, ' +
          'l.UseInCollection, l.SortIndex FROM BSSetLists l ' +
          'JOIN BSCollections c ON c.ID = l.CollectionID ' +
          'WHERE l.CollectionID = :CollectionID AND c.IsPublic = 1 ' +
          'ORDER BY l.SortIndex, l.ID';
        Query.ParamByName('CollectionID').AsInteger := ACollectionID;
        Query.Open;
        while not Query.Eof do begin
          Lists.Add(SetListFromQuery(Query));
          Query.Next;
        end;
        Result := Lists.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Lists.Free;
  end;
end;

function TUserCollectionRepository.ListSetsPublic(
  ASetListID: Integer): TCollectionSets;
begin
  ValidateRecordID(ASetListID, 'set list ID');
  var Items := TList<TCollectionSet>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT s.ID, s.BSSetListID, s.set_num, s.Built, ' +
          's.HaveSpareParts, s.Notes FROM BSSets s ' +
          'JOIN BSSetLists l ON l.ID = s.BSSetListID ' +
          'JOIN BSCollections c ON c.ID = l.CollectionID ' +
          'WHERE s.BSSetListID = :SetListID AND c.IsPublic = 1 ' +
          'ORDER BY s.ID';
        Query.ParamByName('SetListID').AsInteger := ASetListID;
        Query.Open;
        while not Query.Eof do begin
          Items.Add(CollectionSetFromQuery(Query));
          Query.Next;
        end;
        Result := Items.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Items.Free;
  end;
end;

function TUserCollectionRepository.ListPartListsPublic(
  ACollectionID: Integer): TUserPartLists;
begin
  ValidateRecordID(ACollectionID, 'collection ID');
  var Lists := TList<TUserPartList>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT l.ID, l.CollectionID, l.Name, l.SortIndex ' +
          'FROM BSPartLists l JOIN BSCollections c ON c.ID = l.CollectionID ' +
          'WHERE l.CollectionID = :CollectionID AND c.IsPublic = 1 ' +
          'ORDER BY l.SortIndex, l.ID';
        Query.ParamByName('CollectionID').AsInteger := ACollectionID;
        Query.Open;
        while not Query.Eof do begin
          Lists.Add(PartListFromQuery(Query));
          Query.Next;
        end;
        Result := Lists.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Lists.Free;
  end;
end;

function TUserCollectionRepository.ListLoosePartsPublic(
  APartListID: Integer): TLooseParts;
begin
  ValidateRecordID(APartListID, 'part list ID');
  var Items := TList<TLoosePart>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT p.ID, p.BSPartListID, p.Part_num, p.color_id, p.quantity ' +
          'FROM BSLooseParts p JOIN BSPartLists l ON l.ID = p.BSPartListID ' +
          'JOIN BSCollections c ON c.ID = l.CollectionID ' +
          'WHERE p.BSPartListID = :PartListID AND c.IsPublic = 1 ' +
          'ORDER BY p.ID';
        Query.ParamByName('PartListID').AsInteger := APartListID;
        Query.Open;
        while not Query.Eof do begin
          Items.Add(LoosePartFromQuery(Query));
          Query.Next;
        end;
        Result := Items.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Items.Free;
  end;
end;

function TUserCollectionRepository.ListSetListsForUser(AUserID,
  ACollectionID: Integer): TUserSetLists;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  var SetLists := TList<TUserSetList>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT sl.ID, sl.CollectionID, sl.Name, sl.Description, ' +
          'sl.UseInCollection, sl.SortIndex FROM BSSetLists sl ' +
          'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
          'WHERE sl.CollectionID = :CollectionID AND c.UserID = :UserID ' +
          'ORDER BY sl.SortIndex, sl.ID';
        Query.ParamByName('CollectionID').AsInteger := ACollectionID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        while not Query.Eof do begin
          SetLists.Add(SetListFromQuery(Query));
          Query.Next;
        end;
        Result := SetLists.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    SetLists.Free;
  end;
end;

function TUserCollectionRepository.TryGetSetListForUser(AUserID,
  ASetListID: Integer; out ASetList: TUserSetList): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetListID, 'set list ID');
  ASetList := Default(TUserSetList);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT sl.ID, sl.CollectionID, sl.Name, sl.Description, ' +
        'sl.UseInCollection, sl.SortIndex FROM BSSetLists sl ' +
        'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
        'WHERE sl.ID = :SetListID AND c.UserID = :UserID';
      Query.ParamByName('SetListID').AsInteger := ASetListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then
        ASetList := SetListFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.CreateSetListForUser(AUserID,
  ACollectionID: Integer; const AName, ADescription: string;
  AUseInCollection: Boolean): TUserSetList;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  ValidateSetListFields(AName, ADescription);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'INSERT INTO BSSetLists ' +
        '(CollectionID, Name, Description, UseInCollection, SortIndex) ' +
        'SELECT :InsertCollectionID, :Name, :Description, :UseInCollection, ' +
        'COALESCE((SELECT MAX(SortIndex) + 1 FROM BSSetLists ' +
        'WHERE CollectionID = :SortCollectionID), 0) ' +
        'WHERE EXISTS (SELECT 1 FROM BSCollections ' +
        'WHERE ID = :OwnerCollectionID AND UserID = :UserID)';
      Query.ParamByName('InsertCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('SortCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('OwnerCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('Name').AsString := AName.Trim;
      Query.ParamByName('Description').AsString := ADescription;
      Query.ParamByName('UseInCollection').AsInteger := Ord(AUseInCollection);
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      if Query.RowsAffected <> 1 then
        raise ECollectionItemNotFound.Create(
          'The requested collection was not found.');
      Query.SQL.Text :=
        'SELECT ID, CollectionID, Name, Description, UseInCollection, ' +
        'SortIndex FROM BSSetLists WHERE ID = last_insert_rowid()';
      Query.Open;
      if Query.Eof then
        raise Exception.Create('The created set list could not be read.');
      Result := SetListFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.UpdateSetListForUser(AUserID,
  ASetListID: Integer; const AName, ADescription: string;
  AUseInCollection: Boolean): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetListID, 'set list ID');
  ValidateSetListFields(AName, ADescription);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE BSSetLists SET Name = :Name, Description = :Description, ' +
        'UseInCollection = :UseInCollection WHERE ID = :SetListID ' +
        'AND EXISTS (SELECT 1 FROM BSCollections c ' +
        'WHERE c.ID = BSSetLists.CollectionID AND c.UserID = :UserID)';
      Query.ParamByName('Name').AsString := AName.Trim;
      Query.ParamByName('Description').AsString := ADescription;
      Query.ParamByName('UseInCollection').AsInteger := Ord(AUseInCollection);
      Query.ParamByName('SetListID').AsInteger := ASetListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.DeleteSetListForUser(AUserID,
  ASetListID: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetListID, 'set list ID');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'DELETE FROM BSSetLists WHERE ID = :SetListID ' +
        'AND EXISTS (SELECT 1 FROM BSCollections c ' +
        'WHERE c.ID = BSSetLists.CollectionID AND c.UserID = :UserID)';
      Query.ParamByName('SetListID').AsInteger := ASetListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.ListSetsForUser(AUserID,
  ASetListID: Integer): TCollectionSets;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetListID, 'set list ID');
  var Sets := TList<TCollectionSet>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT s.ID, s.BSSetListID, s.set_num, s.Built, ' +
          's.HaveSpareParts, s.Notes FROM BSSets s ' +
          'INNER JOIN BSSetLists sl ON sl.ID = s.BSSetListID ' +
          'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
          'WHERE s.BSSetListID = :SetListID AND c.UserID = :UserID ' +
          'ORDER BY s.ID';
        Query.ParamByName('SetListID').AsInteger := ASetListID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        while not Query.Eof do begin
          Sets.Add(CollectionSetFromQuery(Query));
          Query.Next;
        end;
        Result := Sets.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Sets.Free;
  end;
end;

function TUserCollectionRepository.TryGetSetForUser(AUserID,
  ASetID: Integer; out ASet: TCollectionSet): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetID, 'set ID');
  ASet := Default(TCollectionSet);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT s.ID, s.BSSetListID, s.set_num, s.Built, ' +
        's.HaveSpareParts, s.Notes FROM BSSets s ' +
        'INNER JOIN BSSetLists sl ON sl.ID = s.BSSetListID ' +
        'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
        'WHERE s.ID = :SetID AND c.UserID = :UserID';
      Query.ParamByName('SetID').AsInteger := ASetID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then
        ASet := CollectionSetFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.CreateSetForUser(AUserID,
  ASetListID: Integer; const ASetNumber: string; ABuilt,
  AHaveSpareParts: Boolean; const ANotes: string): TCollectionSet;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetListID, 'set list ID');
  ValidateSetFields(ASetNumber, ANotes);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'INSERT INTO BSSets ' +
        '(BSSetListID, set_num, Built, HaveSpareParts, Notes) ' +
        'SELECT :InsertSetListID, :SetNumber, :Built, :HaveSpareParts, :Notes ' +
        'WHERE EXISTS (SELECT 1 FROM BSSetLists sl ' +
        'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
        'WHERE sl.ID = :OwnerSetListID AND c.UserID = :UserID)';
      Query.ParamByName('InsertSetListID').AsInteger := ASetListID;
      Query.ParamByName('OwnerSetListID').AsInteger := ASetListID;
      Query.ParamByName('SetNumber').AsString := ASetNumber.Trim;
      Query.ParamByName('Built').AsInteger := Ord(ABuilt);
      Query.ParamByName('HaveSpareParts').AsInteger := Ord(AHaveSpareParts);
      Query.ParamByName('Notes').AsString := ANotes;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      if Query.RowsAffected <> 1 then
        raise ECollectionItemNotFound.Create(
          'The requested set list was not found.');
      Query.SQL.Text :=
        'SELECT ID, BSSetListID, set_num, Built, HaveSpareParts, Notes ' +
        'FROM BSSets WHERE ID = last_insert_rowid()';
      Query.Open;
      if Query.Eof then
        raise Exception.Create('The created set could not be read.');
      Result := CollectionSetFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.UpdateSetForUser(AUserID, ASetID: Integer;
  ABuilt, AHaveSpareParts: Boolean; const ANotes: string): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetID, 'set ID');
  if Length(ANotes) > 2000 then
    raise EArgumentException.Create('Set notes are too long.');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE BSSets SET Built = :Built, HaveSpareParts = :HaveSpareParts, ' +
        'Notes = :Notes WHERE ID = :SetID AND EXISTS (' +
        'SELECT 1 FROM BSSetLists sl ' +
        'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
        'WHERE sl.ID = BSSets.BSSetListID AND c.UserID = :UserID)';
      Query.ParamByName('Built').AsInteger := Ord(ABuilt);
      Query.ParamByName('HaveSpareParts').AsInteger := Ord(AHaveSpareParts);
      Query.ParamByName('Notes').AsString := ANotes;
      Query.ParamByName('SetID').AsInteger := ASetID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.DeleteSetForUser(AUserID,
  ASetID: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ASetID, 'set ID');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'DELETE FROM BSSets WHERE ID = :SetID AND EXISTS (' +
        'SELECT 1 FROM BSSetLists sl ' +
        'INNER JOIN BSCollections c ON c.ID = sl.CollectionID ' +
        'WHERE sl.ID = BSSets.BSSetListID AND c.UserID = :UserID)';
      Query.ParamByName('SetID').AsInteger := ASetID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.ListPartListsForUser(AUserID,
  ACollectionID: Integer): TUserPartLists;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  var PartLists := TList<TUserPartList>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT pl.ID, pl.CollectionID, pl.Name, pl.SortIndex ' +
          'FROM BSPartLists pl INNER JOIN BSCollections c ' +
          'ON c.ID = pl.CollectionID ' +
          'WHERE pl.CollectionID = :CollectionID AND c.UserID = :UserID ' +
          'ORDER BY pl.SortIndex, pl.ID';
        Query.ParamByName('CollectionID').AsInteger := ACollectionID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        while not Query.Eof do begin
          PartLists.Add(PartListFromQuery(Query));
          Query.Next;
        end;
        Result := PartLists.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    PartLists.Free;
  end;
end;

function TUserCollectionRepository.TryGetPartListForUser(AUserID,
  APartListID: Integer; out APartList: TUserPartList): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(APartListID, 'part list ID');
  APartList := Default(TUserPartList);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT pl.ID, pl.CollectionID, pl.Name, pl.SortIndex ' +
        'FROM BSPartLists pl INNER JOIN BSCollections c ' +
        'ON c.ID = pl.CollectionID ' +
        'WHERE pl.ID = :PartListID AND c.UserID = :UserID';
      Query.ParamByName('PartListID').AsInteger := APartListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then
        APartList := PartListFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.CreatePartListForUser(AUserID,
  ACollectionID: Integer; const AName: string): TUserPartList;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ACollectionID, 'collection ID');
  ValidatePartListName(AName);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'INSERT INTO BSPartLists (CollectionID, Name, SortIndex) ' +
        'SELECT :InsertCollectionID, :Name, ' +
        'COALESCE((SELECT MAX(SortIndex) + 1 FROM BSPartLists ' +
        'WHERE CollectionID = :SortCollectionID), 0) ' +
        'WHERE EXISTS (SELECT 1 FROM BSCollections ' +
        'WHERE ID = :OwnerCollectionID AND UserID = :UserID) ' +
        'AND NOT EXISTS (SELECT 1 FROM BSPartLists ' +
        'WHERE CollectionID = :DuplicateCollectionID AND Name = :DuplicateName)';
      Query.ParamByName('InsertCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('Name').AsString := AName.Trim;
      Query.ParamByName('SortCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('OwnerCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ParamByName('DuplicateCollectionID').AsInteger := ACollectionID;
      Query.ParamByName('DuplicateName').AsString := AName.Trim;
      Query.ExecSQL;
      if Query.RowsAffected <> 1 then begin
        Query.SQL.Text :=
          'SELECT COUNT(*) FROM BSCollections WHERE ID = :CollectionID ' +
          'AND UserID = :UserID';
        Query.ParamByName('CollectionID').AsInteger := ACollectionID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        if Query.Fields[0].AsInteger = 0 then
          raise ECollectionItemNotFound.Create(
            'The requested collection was not found.');
        raise ECollectionConflict.Create(
          'A part list with this name already exists.');
      end;
      Query.SQL.Text :=
        'SELECT ID, CollectionID, Name, SortIndex FROM BSPartLists ' +
        'WHERE ID = last_insert_rowid()';
      Query.Open;
      if Query.Eof then
        raise Exception.Create('The created part list could not be read.');
      Result := PartListFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.UpdatePartListForUser(AUserID,
  APartListID: Integer; const AName: string): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(APartListID, 'part list ID');
  ValidatePartListName(AName);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE OR IGNORE BSPartLists SET Name = :Name ' +
        'WHERE ID = :PartListID AND EXISTS (' +
        'SELECT 1 FROM BSCollections c ' +
        'WHERE c.ID = BSPartLists.CollectionID AND c.UserID = :UserID)';
      Query.ParamByName('Name').AsString := AName.Trim;
      Query.ParamByName('PartListID').AsInteger := APartListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      var Updated := Query.RowsAffected = 1;
      if not Updated then begin
        Query.SQL.Text :=
          'SELECT COUNT(*) FROM BSPartLists pl ' +
          'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
          'WHERE pl.ID = :PartListID AND c.UserID = :UserID';
        Query.ParamByName('PartListID').AsInteger := APartListID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        if Query.Fields[0].AsInteger <> 0 then
          raise ECollectionConflict.Create(
            'A part list with this name already exists.');
      end;
      Result := Updated;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.DeletePartListForUser(AUserID,
  APartListID: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(APartListID, 'part list ID');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'DELETE FROM BSPartLists WHERE ID = :PartListID AND EXISTS (' +
        'SELECT 1 FROM BSCollections c ' +
        'WHERE c.ID = BSPartLists.CollectionID AND c.UserID = :UserID)';
      Query.ParamByName('PartListID').AsInteger := APartListID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.ListLoosePartsForUser(AUserID,
  APartListID: Integer): TLooseParts;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(APartListID, 'part list ID');
  var Parts := TList<TLoosePart>.Create;
  try
    var Connection := NewConnection(FDatabaseFileName);
    try
      var Query := TFDQuery.Create(nil);
      try
        Query.Connection := Connection;
        Query.SQL.Text :=
          'SELECT lp.ID, lp.BSPartListID, lp.Part_num, lp.color_id, ' +
          'lp.quantity FROM BSLooseParts lp ' +
          'INNER JOIN BSPartLists pl ON pl.ID = lp.BSPartListID ' +
          'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
          'WHERE lp.BSPartListID = :PartListID AND c.UserID = :UserID ' +
          'ORDER BY lp.Part_num, lp.color_id, lp.ID';
        Query.ParamByName('PartListID').AsInteger := APartListID;
        Query.ParamByName('UserID').AsInteger := AUserID;
        Query.Open;
        while not Query.Eof do begin
          Parts.Add(LoosePartFromQuery(Query));
          Query.Next;
        end;
        Result := Parts.ToArray;
      finally
        Query.Free;
      end;
    finally
      Connection.Free;
    end;
  finally
    Parts.Free;
  end;
end;

function TUserCollectionRepository.TryGetLoosePartForUser(AUserID,
  ALoosePartID: Integer; out ALoosePart: TLoosePart): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ALoosePartID, 'loose part ID');
  ALoosePart := Default(TLoosePart);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'SELECT lp.ID, lp.BSPartListID, lp.Part_num, lp.color_id, ' +
        'lp.quantity FROM BSLooseParts lp ' +
        'INNER JOIN BSPartLists pl ON pl.ID = lp.BSPartListID ' +
        'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
        'WHERE lp.ID = :LoosePartID AND c.UserID = :UserID';
      Query.ParamByName('LoosePartID').AsInteger := ALoosePartID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.Open;
      Result := not Query.Eof;
      if Result then
        ALoosePart := LoosePartFromQuery(Query);
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.AddLoosePartForUser(AUserID,
  APartListID: Integer; const APartNumber: string; AColorID,
  AQuantity: Integer): TLoosePart;
const
  cMaximumLoosePartQuantity = 1000000;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(APartListID, 'part list ID');
  ValidateLoosePartFields(APartNumber, AColorID, AQuantity);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      GLoosePartWriteLock.Acquire;
      try
        Connection.StartTransaction;
        try
          Query.SQL.Text :=
            'UPDATE BSLooseParts SET quantity = quantity + :AddedQuantity ' +
            'WHERE BSPartListID = :PartListID AND Part_num = :PartNumber ' +
            'AND color_id = :ColorID AND quantity <= :MaximumExistingQuantity ' +
            'AND EXISTS (SELECT 1 FROM BSPartLists pl ' +
            'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
            'WHERE pl.ID = BSLooseParts.BSPartListID AND c.UserID = :UserID)';
          Query.ParamByName('AddedQuantity').AsInteger := AQuantity;
          Query.ParamByName('PartListID').AsInteger := APartListID;
          Query.ParamByName('PartNumber').AsString := APartNumber.Trim;
          Query.ParamByName('ColorID').AsInteger := AColorID;
          Query.ParamByName('MaximumExistingQuantity').AsInteger :=
            cMaximumLoosePartQuantity - AQuantity;
          Query.ParamByName('UserID').AsInteger := AUserID;
          Query.ExecSQL;
          if Query.RowsAffected = 1 then begin
            Query.SQL.Text :=
              'SELECT ID, BSPartListID, Part_num, color_id, quantity ' +
              'FROM BSLooseParts WHERE BSPartListID = :PartListID ' +
              'AND Part_num = :PartNumber AND color_id = :ColorID';
            Query.ParamByName('PartListID').AsInteger := APartListID;
            Query.ParamByName('PartNumber').AsString := APartNumber.Trim;
            Query.ParamByName('ColorID').AsInteger := AColorID;
            Query.Open;
          end else begin
            Query.Close;
            Query.SQL.Text :=
              'SELECT lp.ID, lp.BSPartListID, lp.Part_num, lp.color_id, ' +
              'lp.quantity FROM BSLooseParts lp ' +
              'INNER JOIN BSPartLists pl ON pl.ID = lp.BSPartListID ' +
              'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
              'WHERE lp.BSPartListID = :PartListID ' +
              'AND lp.Part_num = :PartNumber AND lp.color_id = :ColorID ' +
              'AND c.UserID = :UserID ORDER BY lp.ID';
            Query.ParamByName('PartListID').AsInteger := APartListID;
            Query.ParamByName('PartNumber').AsString := APartNumber.Trim;
            Query.ParamByName('ColorID').AsInteger := AColorID;
            Query.ParamByName('UserID').AsInteger := AUserID;
            Query.Open;
            if not Query.Eof then begin
              var ExistingPart := LoosePartFromQuery(Query);
              if ExistingPart.Quantity > cMaximumLoosePartQuantity - AQuantity then
                raise EArgumentOutOfRangeException.CreateFmt(
                  'Part quantity cannot exceed %d.', [cMaximumLoosePartQuantity]);
              raise Exception.Create(
                'The saved loose part could not be incremented.');
            end;
            Query.Close;
            Query.SQL.Text :=
              'INSERT INTO BSLooseParts ' +
              '(BSPartListID, Part_num, color_id, quantity) ' +
              'SELECT :InsertPartListID, :PartNumber, :ColorID, :Quantity ' +
              'WHERE EXISTS (SELECT 1 FROM BSPartLists pl ' +
              'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
              'WHERE pl.ID = :OwnerPartListID AND c.UserID = :UserID)';
            Query.ParamByName('InsertPartListID').AsInteger := APartListID;
            Query.ParamByName('PartNumber').AsString := APartNumber.Trim;
            Query.ParamByName('ColorID').AsInteger := AColorID;
            Query.ParamByName('Quantity').AsInteger := AQuantity;
            Query.ParamByName('OwnerPartListID').AsInteger := APartListID;
            Query.ParamByName('UserID').AsInteger := AUserID;
            Query.ExecSQL;
            if Query.RowsAffected <> 1 then
              raise ECollectionItemNotFound.Create(
                'The requested part list was not found.');
            Query.SQL.Text :=
              'SELECT ID, BSPartListID, Part_num, color_id, quantity ' +
              'FROM BSLooseParts WHERE ID = last_insert_rowid()';
            Query.Open;
          end;
          if Query.Eof then
            raise Exception.Create('The saved loose part could not be read.');
          Result := LoosePartFromQuery(Query);
          Connection.Commit;
        except
          Connection.Rollback;
          raise;
        end;
      finally
        GLoosePartWriteLock.Release;
      end;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.SetLoosePartQuantityForUser(AUserID,
  ALoosePartID, AQuantity: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ALoosePartID, 'loose part ID');
  ValidateLoosePartFields('part', 0, AQuantity);
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'UPDATE BSLooseParts SET quantity = :Quantity ' +
        'WHERE ID = :LoosePartID AND EXISTS (' +
        'SELECT 1 FROM BSPartLists pl ' +
        'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
        'WHERE pl.ID = BSLooseParts.BSPartListID AND c.UserID = :UserID)';
      Query.ParamByName('Quantity').AsInteger := AQuantity;
      Query.ParamByName('LoosePartID').AsInteger := ALoosePartID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

function TUserCollectionRepository.DeleteLoosePartForUser(AUserID,
  ALoosePartID: Integer): Boolean;
begin
  ValidateUserID(AUserID);
  ValidateRecordID(ALoosePartID, 'loose part ID');
  var Connection := NewConnection(FDatabaseFileName);
  try
    var Query := TFDQuery.Create(nil);
    try
      Query.Connection := Connection;
      Query.SQL.Text :=
        'DELETE FROM BSLooseParts WHERE ID = :LoosePartID AND EXISTS (' +
        'SELECT 1 FROM BSPartLists pl ' +
        'INNER JOIN BSCollections c ON c.ID = pl.CollectionID ' +
        'WHERE pl.ID = BSLooseParts.BSPartListID AND c.UserID = :UserID)';
      Query.ParamByName('LoosePartID').AsInteger := ALoosePartID;
      Query.ParamByName('UserID').AsInteger := AUserID;
      Query.ExecSQL;
      Result := Query.RowsAffected = 1;
    finally
      Query.Free;
    end;
  finally
    Connection.Free;
  end;
end;

initialization
  GLoosePartWriteLock := TCriticalSection.Create;

finalization
  GLoosePartWriteLock.Free;

end.
